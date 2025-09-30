function results = vineyard_sampling(dataInput, n_total, params)
% vineyard_sampling  葡萄园逐周少样本自适应采集模拟（改进版 - 含评价）
% 输出并导出两个表格到 sampling_results.xlsx:
%   sheet1: 'selected_samples' (treeID, ROW, Vine, week, source)
%   sheet2: 'evaluation'       (week, EMD, EMD_norm, MAE, MAE_norm) + 最后一行为 mean
% 同时返回完整的结果包含采样结果和整季评价
%
% 使用示例:
%   params.panel_pct = 0.5; params.coverage_pct=0.3; params.adaptive_pct=0.2;
%   params.gamma_weekVal = 1.4; params.use_neyman = true; params.random_seed=2;
%   results = vineyard_sampling('data.xlsx', 25, params);

%% -------- 参数默认值（如果用户没传则使用） ----------
if nargin < 2 || isempty(n_total)
    n_total = 30;
end
if nargin < 3
    params = struct();
end
% 安全赋默认值（仅在缺失时赋）
if ~isfield(params,'panel_pct'), params.panel_pct = 0.4; end
if ~isfield(params,'coverage_pct'), params.coverage_pct = 0.3; end
if ~isfield(params,'adaptive_pct'), params.adaptive_pct = 0.3; end
if ~isfield(params,'knn_local'), params.knn_local = 6; end
if ~isfield(params,'alpha_localVar'), params.alpha_localVar = 0.8; end
if ~isfield(params,'beta_slope'), params.beta_slope = 0.8; end
if ~isfield(params,'gamma_weekVal'), params.gamma_weekVal = 1.2; end
if ~isfield(params,'use_neyman'), params.use_neyman = true; end
if ~isfield(params,'random_seed'), params.random_seed = 1; end

rng(params.random_seed); % 可复现性

%% -------- 读取数据（支持 table 或 文件名） ----------
if istable(dataInput)
    T = dataInput;
elseif ischar(dataInput) || isstring(dataInput)
    fname = char(dataInput);
    [~,~,ext] = fileparts(fname);
    if any(strcmpi(ext,{'.csv'}))
        T = readtable(fname);
    elseif any(strcmpi(ext,{'.xlsx','.xls'}))
        T = readtable(fname);
    else
        error('文件扩展名须为 .csv 或 .xlsx，或直接传入 table 变量.');
    end
else
    error('dataInput 必须是 table 或 文件名字符串.');
end

% 规范列名查找
varnames = T.Properties.VariableNames;
lnames = lower(varnames);
rowCol = find(strcmp(lnames,'row') | strcmp(lnames,'rows'));
vineCol = find(strcmp(lnames,'vine') | strcmp(lnames,'vines') | strcmp(lnames,'tree'));
weekMask = ~cellfun(@isempty, regexp(lnames, '^week[_]?\d+$', 'once'));
if isempty(rowCol) || isempty(vineCol) || ~any(weekMask)
    error('表格必须包含列 ROW, Vine 和 week1..weekW（不区分大小写）');
end
weekCols = find(weekMask);
rows = double(T{:, rowCol});
vines = double(T{:, vineCol});
coords = double([rows, vines]);
S = double(T{:, weekCols});
[N, W] = size(S);

% 生成 treeID 字符串
treeID = cell(N,1);
for i=1:N, treeID{i} = sprintf('%d_%d', rows(i), vines(i)); end

%% -------- 预计算（使用去年全部 W 周） ----------
allMean = nanmean(S,2);
allVar = nanvar(S,0,2);
allMax = nanmax(S,[],2);
freqHigh = sum(S>=3,2);
slopes = zeros(N,1);
for i=1:N
    xi = find(~isnan(S(i,:)));
    if numel(xi) >= 2
        p = polyfit(xi, S(i, xi), 1);
        slopes(i) = p(1);
    else
        slopes(i) = 0;
    end
end

% 结果容器
results.W = W; results.N = N; results.n_total = n_total; results.params = params;
results.week = cell(W,1); results.EMD = nan(W,1); results.MAE = nan(W,1);

% 为导出准备收集表格数据
out_rows = {}; % 每行: treeID, ROW, Vine, week, source ('sentinel'/'coverage'/'adaptive'/'neyman'/'random')
eval_table = table((1:W)', nan(W,1), nan(W,1), nan(W,1), nan(W,1), 'VariableNames', {'week','EMD','EMD_norm','MAE','MAE_norm'});

%% -------- 每周主循环 ----------
for w = 1:W
    % --- Sentinel ---
    K_panel = max(1, round(n_total * params.panel_pct));
    sentinelScore = zscoreSafe(allVar) + 0.6*zscoreSafe(freqHigh) + 0.3*zscoreSafe(allMax);
    [~, idxS] = sort(sentinelScore, 'descend', 'MissingPlacement','last');
    sentinel_idx = idxS(1:min(K_panel, N));
    
    % --- Coverage (kmeans) ---
    K_cov = max(1, round(n_total * params.coverage_pct));
    K_cov = min(K_cov, N);
    if size(unique(coords,'rows'),1) < K_cov
        coverage_idx = randperm(N, K_cov)';
    else
        try
            opts = statset('MaxIter',300);
            [IDX, C] = kmeans(coords, K_cov, 'Replicates',5, 'Options',opts);
            coverage_idx = zeros(K_cov,1);
            for k = 1:K_cov
                members = find(IDX==k);
                if isempty(members)
                    coverage_idx(k) = randi(N);
                else
                    d = pdist2(coords(members,:), C(k,:));
                    [~,mi] = min(d);
                    coverage_idx(k) = members(mi);
                end
            end
        catch
            [~, ord] = sortrows(coords);
            coverage_idx = ord(1:K_cov);
        end
    end
    
    % --- Adaptive ---
    already = unique([sentinel_idx(:); coverage_idx(:)]);
    K_adapt = n_total - numel(already);
    K_adapt = max(0, K_adapt);
    lastYearVal = S(:, w);
    % 局部差异计算
    D = pdist2(coords, coords);
    [~, knnIdx] = sort(D,2);
    kN = min(params.knn_local, N-1);
    localDiff = zeros(N,1);
    for i = 1:N
        nbrs = knnIdx(i, 2:(1+kN));
        vals = lastYearVal(nbrs);
        localMean = nanmean(vals);
        localDiff(i) = abs(lastYearVal(i) - localMean);
        if isnan(localDiff(i)), localDiff(i)=0; end
    end
    % 风险评分
    risk_base = params.gamma_weekVal*zscoreSafe(lastYearVal) + ...
                params.beta_slope*zscoreSafe(slopes) + ...
                params.alpha_localVar*zscoreSafe(localDiff) + ...
                0.4*zscoreSafe(allVar);
    adapt_idx = [];
    if K_adapt > 0
        [~, rord] = sort(risk_base, 'descend', 'MissingPlacement','last');
        ptr = 1;
        while numel(adapt_idx) < K_adapt && ptr <= N
            cand = rord(ptr); ptr = ptr + 1;
            if ~ismember(cand, already)
                adapt_idx(end+1,1) = cand;
            end
        end
    end
    
    % --- 合并 -> 去重 ---
    selected = unique([sentinel_idx(:); coverage_idx(:); adapt_idx(:)]);
    
    % --- 若不足，Neyman 补样或按 risk 补 ---
    if numel(selected) < n_total
        need = n_total - numel(selected);
        if params.use_neyman
            uniqRows = unique(rows); H = numel(uniqRows);
            Nh = zeros(H,1); sh = zeros(H,1);
            for h = 1:H
                rid = uniqRows(h);
                idxh = find(rows==rid);
                Nh(h) = numel(idxh);
                sh(h) = nanstd(lastYearVal(idxh));
                if isnan(sh(h)), sh(h)=0; end
            end
            if all(sh==0)
                sh = ones(H,1);
            end
            nh = round( n_total * (Nh .* sh) / sum(Nh .* sh) );
            diffN = n_total - sum(nh);
            if diffN ~= 0
                [~,ordAdjust] = sort(sh,'descend');
                k = 1;
                while diffN ~= 0
                    idxAdj = ordAdjust(k);
                    nh(idxAdj) = nh(idxAdj) + sign(diffN);
                    diffN = diffN - sign(diffN);
                    k = k + 1; if k>H, k=1; end
                end
            end
            addIdx = [];
            for h = 1:H
                rid = uniqRows(h); idxh = find(rows==rid);
                cand = setdiff(idxh, selected);
                if isempty(cand), continue; end
                [~, rsub] = sort(risk_base(cand), 'descend', 'MissingPlacement','last');
                take = min(nh(h), numel(rsub));
                addIdx = [addIdx; cand(rsub(1:take))];
            end
            addIdx = unique(addIdx);
            if numel(addIdx) < need
                remaining = setdiff((1:N)', [selected; addIdx]);
                [~, rrem] = sort(risk_base(remaining), 'descend', 'MissingPlacement','last');
                addIdx = [addIdx; remaining(rrem(1:min(need-numel(addIdx), numel(rrem))))];
            end
            selected = unique([selected; addIdx]);
        else
            remaining = setdiff((1:N)', selected);
            [~, rrem] = sort(risk_base(remaining), 'descend', 'MissingPlacement','last');
            addIdx = remaining(rrem(1:min(need, numel(rrem))));
            selected = unique([selected; addIdx]);
        end
    end
    
    % --- 若超额裁剪（保留 sentinel/coverage 优先） ---
    if numel(selected) > n_total
        keepMask = false(N,1);
        keepMask(sentinel_idx) = true; keepMask(coverage_idx) = true;
        curKeep = find(keepMask);
        remaining = setdiff(selected, curKeep);
        needed_from_remaining = n_total - numel(curKeep);
        if needed_from_remaining < 0
            scores = risk_base(selected) + 1000*ismember(selected, sentinel_idx) + 500*ismember(selected, coverage_idx);
            [~, ordSel] = sort(scores, 'descend', 'MissingPlacement','last');
            selected = selected(ordSel(1:n_total));
        else
            [~, rrem] = sort(risk_base(remaining), 'descend', 'MissingPlacement','last');
            pick = remaining(rrem(1:min(needed_from_remaining, numel(rrem))));
            selected = unique([curKeep; pick]);
        end
    end
    
    % 再保底随机补齐
    if numel(selected) < n_total
        remaining = setdiff((1:N)', selected);
        extra = remaining(randperm(numel(remaining), n_total - numel(selected)));
        selected = [selected; extra];
    end
    selected = selected(1:n_total);
    
    % 评估（使用去年同周作为真值）
    fullWeek = S(:, w);
    sampWeek = fullWeek(selected);
    validFull = ~isnan(fullWeek);
    validSamp = ~isnan(sampWeek);
    fullHist = histcounts(fullWeek(validFull), 0:5, 'Normalization', 'probability');
    sampHist = histcounts(sampWeek(validSamp), 0:5, 'Normalization', 'probability');
    emdVal = sum(abs(cumsum(fullHist) - cumsum(sampHist))); % 0..(K-1)
    maeVal = abs(nanmean(sampWeek) - nanmean(fullWeek));     % 0..4
    results.week{w}.selected = selected;
    results.week{w}.sentinel = sentinel_idx;
    results.week{w}.coverage = coverage_idx;
    results.week{w}.adaptive = adapt_idx;
    results.week{w}.EMD = emdVal;
    results.week{w}.MAE = maeVal;
    results.EMD(w) = emdVal; results.MAE(w) = maeVal;
    
    % 填充导出表格的行（标注来源）
    % 先标注 sentinel / coverage / adaptive 属于哪一类（若同一点来自多类，以 Sentinel 优先，Coverage 次之）
    for iSel = 1:numel(selected)
        idx = selected(iSel);
        if ismember(idx, sentinel_idx)
            src = 'sentinel';
        elseif ismember(idx, coverage_idx)
            src = 'coverage';
        elseif ismember(idx, adapt_idx)
            src = 'adaptive';
        else
            src = 'neyman';
        end
        out_rows(end+1,:) = {treeID{idx}, rows(idx), vines(idx), w, src}; %#ok<AGROW>
    end
    
    % 写 evaluation 表格
    K = 5;
    eval_table.week(w) = w;
    eval_table.EMD(w) = emdVal;
    eval_table.EMD_norm(w) = emdVal / (K-1);
    eval_table.MAE(w) = maeVal;
    eval_table.MAE_norm(w) = maeVal / (K-1); % note: denom 4
    fprintf('Week %2d: EMD=%.4f, EMD_norm=%.4f, MAE=%.4f, MAE_norm=%.4f\n', ...
        w, eval_table.EMD(w), eval_table.EMD_norm(w), eval_table.MAE(w), eval_table.MAE_norm(w));
end

% 年度平均行加入到 eval_table 最后一行
meanRow = {'mean', nanmean(eval_table.EMD), nanmean(eval_table.EMD_norm), nanmean(eval_table.MAE), nanmean(eval_table.MAE_norm)};

% 导出 selected 表 & evaluation 表为 Excel
selected_tbl = cell2table(out_rows, 'VariableNames', {'treeID','ROW','Vine','week','source'});
eval_table2 = eval_table;

% 写 Excel（两个 sheet），若文件已存在则覆盖
outFile = 'sampling_results.xlsx';
try
    writetable(selected_tbl, outFile, 'Sheet', 'selected_samples');
    writetable(eval_table2, outFile, 'Sheet', 'evaluation');
    % 追加 mean 行到 evaluation（简单方法：把 mean 写入第 W+2 行）
    warning('off','MATLAB:xlswrite:AddSheet'); %#ok<*WNOFF>
    meanCell = { 'mean', meanRow{2}, meanRow{3}, meanRow{4}, meanRow{5} };
    % 写入第 W+2 行（标题占第1行，数据占第2..W+1）
    xlswrite(outFile, meanCell, 'evaluation', sprintf('A%d', W+2));
    warning('on','MATLAB:xlswrite:AddSheet');
    fprintf('已导出 Excel: %s (sheets: selected_samples, evaluation)\n', outFile);
catch ME
    % 若 xlswrite 在某平台不可用，则退为写 CSV 两个文件
    writetable(selected_tbl, 'selected_samples_by_week.csv');
    writetable(eval_table2, 'evaluation_by_week.csv');
    fprintf('环境不支持 xlswrite - 已导出 CSV: selected_samples_by_week.csv, evaluation_by_week.csv\n');
end

results.selected_table = selected_tbl;
results.evaluation_table = eval_table2;

%% -------- 整季评价流程（整合自第二部分代码） ----------
EMD = eval_table.EMD;
EMDn = eval_table.EMD_norm;
MAE = eval_table.MAE;
MAEn = eval_table.MAE_norm;

% 计算各种统计指标
summary.mean_EMD = mean(EMD);
summary.std_EMD  = std(EMD);
summary.max_EMD  = max(EMD);

summary.mean_MAE = mean(MAE);
summary.std_MAE  = std(MAE);

% 阈值统计（这里设定 EMD <= 0.1 视为可接受）
t = 0.1;
summary.pct_weeks_EMD_below_t = sum(EMD <= t) / W;

% 复合评分（权重可改）
summary.score_weighted = 0.6*mean(EMDn) + 0.3*mean(MAEn) + 0.1*std(EMDn);

% 将评价结果加入到 results 结构体中
results.summary = summary;

% 输出为表格，便于对比
summary_table = struct2table(summary);
disp('===== 本次参数设置的整季评价 =====');
disp(summary_table);

end

%% ---------- 辅助函数 ----------
function z = zscoreSafe(x)
    x = double(x);
    if all(isnan(x))
        z = zeros(size(x)); return;
    end
    xm = nanmean(x(:));
    xs = nanstd(x(:));
    if xs == 0 || isnan(xs)
        z = (x - xm);
    else
        z = (x - xm) / xs;
    end
    z(isnan(z)) = 0;
end