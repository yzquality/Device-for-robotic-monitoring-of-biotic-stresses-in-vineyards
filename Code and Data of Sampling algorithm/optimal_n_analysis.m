function [optimal_n_results, cost_benefit_table] = optimal_n_analysis(optimization_results)
% optimal_n_analysis  分析最优样本数量n的成本效益平衡
% 帮助确定在可接受的score范围内，最小的n值是多少
%
% 输入:
%   optimization_results - parameter_optimization函数的输出结果表格
%
% 输出:
%   optimal_n_results - 分析结果结构体
%   cost_benefit_table - 成本效益分析表格

%% 数据预处理
if nargin < 1 || isempty(optimization_results)
    error('请先运行 parameter_optimization 函数获取结果表格');
end

% 去除无效结果
valid_results = optimization_results(~isnan(optimization_results.score_weighted), :);

fprintf('===== 样本数量n的成本效益分析 =====\n');
fprintf('有效结果数量: %d\n\n', height(valid_results));

%% 1. 按n值分组分析每个n的最佳score
n_values = unique(valid_results.n);
n_summary = table();

for i = 1:length(n_values)
    n = n_values(i);
    n_data = valid_results(valid_results.n == n, :);
    
    n_summary.n(i) = n;
    n_summary.min_score(i) = min(n_data.score_weighted);
    n_summary.mean_score(i) = mean(n_data.score_weighted);
    n_summary.max_score(i) = max(n_data.score_weighted);
    n_summary.std_score(i) = std(n_data.score_weighted);
    n_summary.combinations_tested(i) = height(n_data);
    
    % 找到该n值下的最佳参数组合
    [~, best_idx] = min(n_data.score_weighted);
    best_combo = n_data(best_idx, :);
    n_summary.best_panel_pct(i) = best_combo.panel_pct;
    n_summary.best_coverage_pct(i) = best_combo.coverage_pct;
    n_summary.best_adaptive_pct(i) = best_combo.adaptive_pct;
end

% 按n值排序
n_summary = sortrows(n_summary, 'n');

fprintf('各n值的最佳score表现:\n');
disp(n_summary(:, {'n', 'min_score', 'mean_score', 'std_score'}));

%% 2. 寻找成本效益最优点
% 计算score改善的边际效益递减点
score_improvement = [];
cost_increase = [];

for i = 2:height(n_summary)
    % score改善（负数表示变好）
    improvement = n_summary.min_score(i-1) - n_summary.min_score(i);
    score_improvement = [score_improvement; improvement];
    
    % 成本增加（样本数量增加）
    cost = n_summary.n(i) - n_summary.n(i-1);
    cost_increase = [cost_increase; cost];
end

% 边际效益（score改善 / 成本增加）
marginal_benefit = score_improvement ./ cost_increase;

% 成本效益分析表
cost_benefit_table = table();
for i = 1:length(marginal_benefit)
    cost_benefit_table.from_n(i) = n_summary.n(i);
    cost_benefit_table.to_n(i) = n_summary.n(i+1);
    cost_benefit_table.from_score(i) = n_summary.min_score(i);
    cost_benefit_table.to_score(i) = n_summary.min_score(i+1);
    cost_benefit_table.score_improvement(i) = score_improvement(i);
    cost_benefit_table.cost_increase(i) = cost_increase(i);
    cost_benefit_table.marginal_benefit(i) = marginal_benefit(i);
    cost_benefit_table.improvement_pct(i) = (score_improvement(i) / n_summary.min_score(i)) * 100;
end

fprintf('\n成本效益分析 (边际效益递减分析):\n');
disp(cost_benefit_table);

%% 3. 定义可接受的score阈值
% 方法1: 基于最优score的相对阈值
best_overall_score = min(n_summary.min_score);
tolerance_levels = [0.05, 0.10, 0.15, 0.20, 0.25];  % 5%, 10%, 15%, 20%, 25%容忍度

fprintf('\n===== 不同容忍度下的最小n值建议 =====\n');
recommendation_table = table();

for i = 1:length(tolerance_levels)
    tol = tolerance_levels(i);
    acceptable_score = best_overall_score * (1 + tol);
    
    % 找到满足此阈值的最小n
    acceptable_n = n_summary(n_summary.min_score <= acceptable_score, :);
    
    if ~isempty(acceptable_n)
        min_n = min(acceptable_n.n);
        actual_score = acceptable_n.min_score(acceptable_n.n == min_n);
        
        recommendation_table.tolerance_pct(i) = tol * 100;
        recommendation_table.acceptable_score(i) = acceptable_score;
        recommendation_table.recommended_n(i) = min_n;
        recommendation_table.actual_best_score(i) = actual_score(1);
        recommendation_table.score_loss_pct(i) = ((actual_score(1) - best_overall_score) / best_overall_score) * 100;
        
        fprintf('容忍度 %2.0f%%: 可接受score ≤ %.4f, 推荐 n = %d (实际score = %.4f)\n', ...
            tol*100, acceptable_score, min_n, actual_score(1));
    else
        recommendation_table.tolerance_pct(i) = tol * 100;
        recommendation_table.acceptable_score(i) = acceptable_score;
        recommendation_table.recommended_n(i) = NaN;
        recommendation_table.actual_best_score(i) = NaN;
        recommendation_table.score_loss_pct(i) = NaN;
    end
end

%% 4. 寻找"拐点" - 边际效益显著下降的点
% 找到边际效益小于某个阈值的第一个点
benefit_threshold = 0.001;  % 边际效益阈值，可调整
elbow_point_idx = find(marginal_benefit < benefit_threshold, 1);

if ~isempty(elbow_point_idx)
    elbow_n = cost_benefit_table.to_n(elbow_point_idx);
    elbow_score = cost_benefit_table.to_score(elbow_point_idx);
    fprintf('\n===== "拐点"分析 =====\n');
    fprintf('边际效益显著下降点: n = %d, score = %.4f\n', elbow_n, elbow_score);
    fprintf('继续增加样本的边际效益 < %.3f\n', benefit_threshold);
else
    elbow_n = NaN;
    elbow_score = NaN;
    fprintf('\n在测试范围内未发现明显的边际效益拐点\n');
end

%% 5. 综合推荐
fprintf('\n===== 综合推荐 =====\n');

% 找到性价比最高的n值（边际效益最大的区间的终点）
[~, max_benefit_idx] = max(marginal_benefit);
optimal_n_efficiency = cost_benefit_table.to_n(max_benefit_idx);
optimal_score_efficiency = cost_benefit_table.to_score(max_benefit_idx);

fprintf('1. 性价比最优推荐: n = %d (score = %.4f)\n', optimal_n_efficiency, optimal_score_efficiency);

% 保守推荐（10%容忍度）
conservative_idx = find(recommendation_table.tolerance_pct == 10);
if ~isempty(conservative_idx) && ~isnan(recommendation_table.recommended_n(conservative_idx))
    conservative_n = recommendation_table.recommended_n(conservative_idx);
    conservative_score = recommendation_table.actual_best_score(conservative_idx);
    fprintf('2. 保守推荐 (10%%容忍): n = %d (score = %.4f)\n', conservative_n, conservative_score);
else
    fprintf('2. 保守推荐: 需要更大的n值\n');
end

% 激进推荐（20%容忍度）
aggressive_idx = find(recommendation_table.tolerance_pct == 20);
if ~isempty(aggressive_idx) && ~isnan(recommendation_table.recommended_n(aggressive_idx))
    aggressive_n = recommendation_table.recommended_n(aggressive_idx);
    aggressive_score = recommendation_table.actual_best_score(aggressive_idx);
    fprintf('3. 激进推荐 (20%%容忍): n = %d (score = %.4f)\n', aggressive_n, aggressive_score);
else
    fprintf('3. 激进推荐: 需要更大的n值\n');
end

%% 6. 可视化分析 - 论文格式
try
    % 设置论文级别的图形参数
    figure('Position', [100, 100, 1600, 1000], 'Color', 'white');
    set(0, 'DefaultAxesFontName', 'Times New Roman');
    set(0, 'DefaultAxesFontSize', 12);
    set(0, 'DefaultTextFontName', 'Times New Roman');
    set(0, 'DefaultTextFontSize', 12);
    
    % 子图1: Sample Size vs Optimal Score
    subplot(2, 3, 1);
    h1 = plot(n_summary.n, n_summary.min_score, 'o-', 'Color', [0 0.4470 0.7410], ...
        'LineWidth', 2.5, 'MarkerSize', 8, 'MarkerFaceColor', [0 0.4470 0.7410]);
    hold on;
    % 标记推荐点
    if exist('optimal_n_efficiency', 'var')
        h2 = plot(optimal_n_efficiency, optimal_score_efficiency, 'p', ...
            'MarkerSize', 15, 'LineWidth', 2, 'Color', [0.8500 0.3250 0.0980], ...
            'MarkerFaceColor', [0.8500 0.3250 0.0980]);
        text(optimal_n_efficiency + 1, optimal_score_efficiency, 'Optimal', ...
            'FontSize', 11, 'Color', [0.8500 0.3250 0.0980], 'FontWeight', 'bold');
    end
    xlabel('Sample Size (n)', 'FontWeight', 'bold');
    ylabel('Weighted Score', 'FontWeight', 'bold');
    title('(a) Sample Size vs Optimal Performance', 'FontWeight', 'bold');
    grid on; grid minor;
    set(gca, 'GridAlpha', 0.3, 'MinorGridAlpha', 0.1);
    box on;
    
    % 子图2: 边际效益
    subplot(2, 3, 2);
    colors = parula(length(marginal_benefit));
    h3 = bar(cost_benefit_table.to_n, marginal_benefit, 'FaceColor', 'flat');
    h3.CData = colors;
    xlabel('Sample Size (n)', 'FontWeight', 'bold');
    ylabel('Marginal Benefit', 'FontWeight', 'bold');
    title('(b) Marginal Benefit Analysis', 'FontWeight', 'bold');
    grid on; grid minor;
    set(gca, 'GridAlpha', 0.3, 'MinorGridAlpha', 0.1);
    box on;
    
    % 子图3: 相对改善百分比
    subplot(2, 3, 3);
    h4 = plot(cost_benefit_table.to_n, cost_benefit_table.improvement_pct, 'o-', ...
        'Color', [0.4660 0.6740 0.1880], 'LineWidth', 2.5, 'MarkerSize', 8, ...
        'MarkerFaceColor', [0.4660 0.6740 0.1880]);
    xlabel('Sample Size (n)', 'FontWeight', 'bold');
    ylabel('Score Improvement (%)', 'FontWeight', 'bold');
    title('(c) Relative Performance Improvement', 'FontWeight', 'bold');
    grid on; grid minor;
    set(gca, 'GridAlpha', 0.3, 'MinorGridAlpha', 0.1);
    box on;
    
    % 子图4: 容忍度 vs 推荐样本数
    subplot(2, 3, 4);
    valid_rec = recommendation_table(~isnan(recommendation_table.recommended_n), :);
    h5 = plot(valid_rec.tolerance_pct, valid_rec.recommended_n, 'o-', ...
        'Color', [0.4940 0.1840 0.5560], 'LineWidth', 2.5, 'MarkerSize', 8, ...
        'MarkerFaceColor', [0.4940 0.1840 0.5560]);
    xlabel('Tolerance Level (%)', 'FontWeight', 'bold');
    ylabel('Recommended Sample Size', 'FontWeight', 'bold');
    title('(d) Tolerance vs Required Sample Size', 'FontWeight', 'bold');
    grid on; grid minor;
    set(gca, 'GridAlpha', 0.3, 'MinorGridAlpha', 0.1);
    box on;
    
    % 子图5: 稳定性分析
    subplot(2, 3, 5);
    h6 = plot(n_summary.n, n_summary.std_score, 'o-', ...
        'Color', [0.3010 0.7450 0.9330], 'LineWidth', 2.5, 'MarkerSize', 8, ...
        'MarkerFaceColor', [0.3010 0.7450 0.9330]);
    xlabel('Sample Size (n)', 'FontWeight', 'bold');
    ylabel('Score Standard Deviation', 'FontWeight', 'bold');
    title('(e) Performance Stability Analysis', 'FontWeight', 'bold');
    grid on; grid minor;
    set(gca, 'GridAlpha', 0.3, 'MinorGridAlpha', 0.1);
    box on;
    
    % 子图6: 成本效益散点图（改进版）
    subplot(2, 3, 6);
    % 使用颜色映射表示不同的n值
    scatter_colors = n_summary.n / max(n_summary.n);
    h7 = scatter(n_summary.n, n_summary.min_score, n_summary.n*4, scatter_colors, ...
        'filled', 'MarkerEdgeColor', 'black', 'LineWidth', 1);
    colormap(parula);
    colorbar('Label', 'Normalized Sample Size');
    xlabel('Sample Size (n)', 'FontWeight', 'bold');
    ylabel('Optimal Weighted Score', 'FontWeight', 'bold');
    title('(f) Cost-Benefit Trade-off Analysis', 'FontWeight', 'bold');
    grid on; grid minor;
    set(gca, 'GridAlpha', 0.3, 'MinorGridAlpha', 0.1);
    box on;
    
    % 设置整体标题
    sgtitle('Sample Size Optimization for Vineyard Disease Sampling', ...
        'FontSize', 16, 'FontWeight', 'bold', 'FontName', 'Times New Roman');
    
    % 调整子图间距
    set(gcf, 'Units', 'normalized');
    subplot_positions = [
        0.08, 0.55, 0.25, 0.35;  % subplot 1
        0.38, 0.55, 0.25, 0.35;  % subplot 2
        0.68, 0.55, 0.25, 0.35;  % subplot 3
        0.08, 0.10, 0.25, 0.35;  % subplot 4
        0.38, 0.10, 0.25, 0.35;  % subplot 5
        0.68, 0.10, 0.25, 0.35   % subplot 6
    ];
    
    for i = 1:6
        subplot(2, 3, i);
        set(gca, 'Position', subplot_positions(i, :));
        set(gca, 'FontName', 'Times New Roman', 'FontSize', 11);
        set(gca, 'LineWidth', 1);
    end
    
    % 保存高分辨率图片（适合论文）
    print(gcf, 'optimal_n_analysis_paper', '-dpng', '-r300');  % 300 DPI
    print(gcf, 'optimal_n_analysis_paper', '-depsc', '-r300'); % EPS格式
    fprintf('\n高分辨率分析图表已保存为:\n');
    fprintf('  - optimal_n_analysis_paper.png (PNG format)\n');
    fprintf('  - optimal_n_analysis_paper.eps (EPS format)\n');
    
catch ME
    fprintf('绘图过程出错: %s\n', ME.message);
end

%% 7. 导出结果
try
    % 导出详细分析结果
    writetable(n_summary, 'n_summary_analysis.xlsx', 'Sheet', 'N值汇总');
    writetable(cost_benefit_table, 'n_summary_analysis.xlsx', 'Sheet', '成本效益分析');
    writetable(recommendation_table, 'n_summary_analysis.xlsx', 'Sheet', '推荐方案');
    fprintf('详细分析结果已导出到: n_summary_analysis.xlsx\n');
catch
    writetable(n_summary, 'n_summary_analysis.csv');
    writetable(cost_benefit_table, 'cost_benefit_analysis.csv');
    writetable(recommendation_table, 'recommendation_analysis.csv');
    fprintf('详细分析结果已导出到CSV文件\n');
end

%% 输出结果结构体
optimal_n_results = struct();
optimal_n_results.n_summary = n_summary;
optimal_n_results.best_overall_score = best_overall_score;
optimal_n_results.optimal_n_efficiency = optimal_n_efficiency;
optimal_n_results.optimal_score_efficiency = optimal_score_efficiency;
optimal_n_results.elbow_point_n = elbow_n;
optimal_n_results.elbow_point_score = elbow_score;
optimal_n_results.recommendation_table = recommendation_table;

fprintf('\n===== 分析完成 =====\n');
fprintf('建议根据你的实际需求选择合适的n值:\n');
fprintf('? 追求最高精度: n = %d\n', max(n_summary.n));
fprintf('? 性价比最优: n = %d\n', optimal_n_efficiency);
fprintf('? 实用平衡: 参考10%%或15%%容忍度的推荐\n');

end