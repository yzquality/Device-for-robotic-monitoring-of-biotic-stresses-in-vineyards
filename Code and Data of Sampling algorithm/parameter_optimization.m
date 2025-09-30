function optimization_results = parameter_optimization(dataInput)
% parameter_optimization  葡萄园采样参数优化
% 系统测试不同的 n 和参数组合，找到最优的 score_weighted
%
% 输入:
%   dataInput - 数据文件路径或table变量
%
% 输出:
%   optimization_results - 包含所有测试结果的表格
%
% 使用示例:
%   results = parameter_optimization('data.xlsx');

%% 参数设置
% n 的变化范围: 16-40
n_values = 16:1:40;  % 每隔2取一个值，可以改为 16:40 如果要测试所有值

% 参数组合设置
% panel_pct: 0.3-0.5, coverage_pct: 0.3-0.5, adaptive_pct: 0.2-0.3
% 约束: panel_pct + coverage_pct + adaptive_pct = 1

% 生成所有可能的参数组合（确保和为1）
param_combinations = [];
step_size = 0.05;  % 参数步长，可以调整精度

panel_range = 0.3:step_size:0.5;
coverage_range = 0.3:step_size:0.5;
adaptive_range = 0.2:step_size:0.3;

fprintf('正在生成参数组合...\n');
for panel = panel_range
    for coverage = coverage_range
        for adaptive = adaptive_range
            % 检查三个参数和是否为1（允许小的浮点误差）
            if abs(panel + coverage + adaptive - 1.0) < 1e-6
                param_combinations = [param_combinations; panel, coverage, adaptive];
            end
        end
    end
end

fprintf('找到 %d 个有效参数组合\n', size(param_combinations, 1));

%% 固定其他参数
fixed_params.gamma_weekVal = 1.2;
fixed_params.use_neyman = true;
fixed_params.random_seed = 1;  % 固定随机种子确保结果可重现
fixed_params.knn_local = 6;
fixed_params.alpha_localVar = 0.8;
fixed_params.beta_slope = 0.8;

%% 初始化结果存储
results_table = [];

%% 主循环：遍历所有组合
total_combinations = length(n_values) * size(param_combinations, 1);
current_combination = 0;

fprintf('开始参数优化，共 %d 种组合...\n', total_combinations);
fprintf('进度: ');

for i = 1:length(n_values)
    n = n_values(i);
    
    for j = 1:size(param_combinations, 1)
        current_combination = current_combination + 1;
        
        % 显示进度
        if mod(current_combination, 50) == 0 || current_combination == total_combinations
            fprintf('%d/%d ', current_combination, total_combinations);
        end
        
        % 设置当前参数组合
        params = fixed_params;
        params.panel_pct = param_combinations(j, 1);
        params.coverage_pct = param_combinations(j, 2);
        params.adaptive_pct = param_combinations(j, 3);
        
        try
            % 运行采样算法
            results = vineyard_sampling(dataInput, n, params);
            
            % 提取score_weighted
            score = results.summary.score_weighted;
            
            % 存储结果
            new_row = [n, params.panel_pct, params.coverage_pct, params.adaptive_pct, score];
            results_table = [results_table; new_row];
            
        catch ME
            % 如果某个组合出错，记录NaN并继续
            fprintf('\n警告: n=%d, panel=%.2f, coverage=%.2f, adaptive=%.2f 组合出错: %s\n', ...
                n, param_combinations(j,1), param_combinations(j,2), param_combinations(j,3), ME.message);
            new_row = [n, param_combinations(j,1), param_combinations(j,2), param_combinations(j,3), NaN];
            results_table = [results_table; new_row];
        end
    end
end

fprintf('\n优化完成！\n');

%% 创建结果表格
optimization_results = array2table(results_table, ...
    'VariableNames', {'n', 'panel_pct', 'coverage_pct', 'adaptive_pct', 'score_weighted'});

%% 排序并显示最优结果
% 按score_weighted升序排序（越小越好）
optimization_results = sortrows(optimization_results, 'score_weighted');

%% 显示结果摘要
fprintf('\n===== 参数优化结果摘要 =====\n');
fprintf('总共测试了 %d 种参数组合\n', height(optimization_results));

% 显示前10个最优结果
fprintf('\n前10个最优结果（score_weighted最小）:\n');
top_10 = optimization_results(1:min(10, height(optimization_results)), :);
disp(top_10);

% 显示最优结果的详细信息
best_result = optimization_results(1, :);
fprintf('\n===== 最优参数组合 =====\n');
fprintf('n = %d\n', best_result.n);
fprintf('panel_pct = %.3f\n', best_result.panel_pct);
fprintf('coverage_pct = %.3f\n', best_result.coverage_pct);
fprintf('adaptive_pct = %.3f\n', best_result.adaptive_pct);
fprintf('score_weighted = %.6f\n', best_result.score_weighted);

%% 导出完整结果到Excel
try
    output_file = 'parameter_optimization_results.xlsx';
    writetable(optimization_results, output_file);
    fprintf('\n完整结果已导出到: %s\n', output_file);
catch
    % 如果Excel导出失败，导出为CSV
    output_file = 'parameter_optimization_results.csv';
    writetable(optimization_results, output_file);
    fprintf('\n完整结果已导出到: %s\n', output_file);
end

%% 可选：绘制结果分析图
try
    figure('Position', [100, 100, 1200, 800]);
    
    % 子图1：score vs n（不同参数组合的散点图）
    subplot(2, 2, 1);
    scatter(optimization_results.n, optimization_results.score_weighted, 20, 'filled', 'alpha', 0.6);
    xlabel('n (样本数量)');
    ylabel('Score Weighted');
    title('Score vs 样本数量');
    grid on;
    
    % 子图2：score vs panel_pct
    subplot(2, 2, 2);
    scatter(optimization_results.panel_pct, optimization_results.score_weighted, 20, 'filled', 'alpha', 0.6);
    xlabel('Panel Percentage');
    ylabel('Score Weighted');
    title('Score vs Panel Percentage');
    grid on;
    
    % 子图3：score vs coverage_pct
    subplot(2, 2, 3);
    scatter(optimization_results.coverage_pct, optimization_results.score_weighted, 20, 'filled', 'alpha', 0.6);
    xlabel('Coverage Percentage');
    ylabel('Score Weighted');
    title('Score vs Coverage Percentage');
    grid on;
    
    % 子图4：score vs adaptive_pct
    subplot(2, 2, 4);
    scatter(optimization_results.adaptive_pct, optimization_results.score_weighted, 20, 'filled', 'alpha', 0.6);
    xlabel('Adaptive Percentage');
    ylabel('Score Weighted');
    title('Score vs Adaptive Percentage');
    grid on;
    
    sgtitle('参数优化结果分析');
    
    % 保存图片
    saveas(gcf, 'parameter_optimization_analysis.png');
    fprintf('结果分析图已保存为: parameter_optimization_analysis.png\n');
    
catch ME
    fprintf('绘图过程中出现错误: %s\n', ME.message);
end

%% 统计分析
fprintf('\n===== 统计分析 =====\n');
fprintf('Score统计信息:\n');
fprintf('  最小值: %.6f\n', min(optimization_results.score_weighted));
fprintf('  最大值: %.6f\n', max(optimization_results.score_weighted));
fprintf('  平均值: %.6f\n', mean(optimization_results.score_weighted));
fprintf('  标准差: %.6f\n', std(optimization_results.score_weighted));

% 分析最优n值的分布
fprintf('\nScore < %.4f 的最优组合中，n的分布:\n', prctile(optimization_results.score_weighted, 10));
top_10_percent = optimization_results(optimization_results.score_weighted < prctile(optimization_results.score_weighted, 10), :);
n_counts = tabulate(top_10_percent.n);
for i = 1:size(n_counts, 1)
    fprintf('  n=%d: %d次 (%.1f%%)\n', n_counts(i,1), n_counts(i,2), n_counts(i,3));
end

end