"""I0 六维盲评汇总：逐维均值、总分差、bootstrap 95%CI、评分者一致性 κ。

用法：
    python aggregate.py <评分 CSV 目录> [--out 报告.md]

CSV 约定（由评分表.html 导出，UTF-8 BOM 容忍）：
    表头 rater,R1_<维度>,R2_<维度>...；每行一位评分者的 6 维打分（1–5 整数）。
"""
import csv, glob, os, random, sys
from itertools import combinations

DIMS = ['风格统一', '配色', '版式层级', '图形语言', '内容观感', '界面活力']


def load(folder):
    """读取目录内所有 score-*.csv，返回 (评分者编号列表, {编号: {列: 分值}})。"""
    rows = {}
    for path in sorted(glob.glob(os.path.join(folder, '*.csv'))):
        with open(path, encoding='utf-8-sig', newline='') as f:
            for r in csv.DictReader(f):
                rater = (r.get('rater') or '').strip()
                if not rater:
                    continue
                rows[rater] = {k.strip(): int(v) for k, v in r.items() if k.strip() and k.strip() != 'rater'}
    return sorted(rows), rows


def mean(xs):
    return sum(xs) / len(xs) if xs else 0.0


def cohen_kappa(a, b):
    """两位评分者对同一组二元判定的 Cohen's κ。"""
    n = len(a)
    if n == 0:
        return 0.0
    po = sum(1 for x, y in zip(a, b) if x == y) / n
    pa1, pb1 = sum(a) / n, sum(b) / n
    pe = pa1 * pb1 + (1 - pa1) * (1 - pb1)
    if pe == 1:  # 双方判定完全相同且无方差：一致为 1，否则 0
        return 1.0 if po == 1 else 0.0
    return (po - pe) / (1 - pe)


def pairwise_kappa(raters, rows, dim):
    """所有评分者两两之间、对「该维谁更好」判定的一致性均值。

    判定为二元：R1 该维得分 > R2 记 1，否则记 0（并列归入 0）。
    """
    labels = {}
    for r in raters:
        labels[r] = [1 if rows[r][f'R1_{dim}'] > rows[r][f'R2_{dim}'] else 0 for dim in DIMS]
    ks = [cohen_kappa(labels[a], labels[b]) for a, b in combinations(raters, 2)]
    return mean(ks)


def bootstrap_ci(diffs, iters=10000, seed=20261128, alpha=0.05):
    """对人均总分差做 percentile bootstrap，返回 (下界, 上界)。"""
    random.seed(seed)
    n = len(diffs)
    stats = []
    for _ in range(iters):
        stats.append(mean([diffs[random.randrange(n)] for _ in range(n)]))
    stats.sort()
    return stats[int(iters * alpha / 2)], stats[int(iters * (1 - alpha / 2)) - 1]


def main():
    folder = sys.argv[1]
    out = None
    if '--out' in sys.argv:
        out = sys.argv[sys.argv.index('--out') + 1]

    raters, rows = load(folder)
    if not raters:
        print('未找到评分 CSV；先生成 score-*.csv 再汇总')
        return 1

    lines = ['| 维度 | R1 均值 | R2 均值 | 差值(R2-R1) | 领先方 |', '|---|---|---|---|---|']
    lead = 0
    for dim in DIMS:
        a = mean([rows[r][f'R1_{dim}'] for r in raters])
        b = mean([rows[r][f'R2_{dim}'] for r in raters])
        diff = b - a
        who = 'R2' if diff > 0 else ('R1' if diff < 0 else '持平')
        if abs(diff) > 0:
            lead += 1 if who == 'R2' else 0
        lines.append(f'| {dim} | {a:.2f} | {b:.2f} | {diff:+.2f} | {who} |')

    totals_r1 = [sum(rows[r][f'R1_{d}'] for d in DIMS) for r in raters]
    totals_r2 = [sum(rows[r][f'R2_{d}'] for d in DIMS) for r in raters]
    diffs = [b - a for a, b in zip(totals_r1, totals_r2)]
    lo, hi = bootstrap_ci(diffs)
    total_mean = mean(diffs)

    kappas = {d: pairwise_kappa(raters, rows, d) for d in DIMS}
    kappa_mean = mean(list(kappas.values()))

    lines += [
        '',
        f'- 有效样本：**{len(raters)}** 人（编号 {raters[0]}–{raters[-1]}）',
        f'- R1 总分均值：**{mean(totals_r1):.2f}** / 30；R2 总分均值：**{mean(totals_r2):.2f}** / 30',
        f'- 人均总分差（R2−R1）：**{total_mean:+.2f}**，bootstrap 95%CI **[{lo:+.2f}, {hi:+.2f}]**（10,000 次）',
        f'- R2 领先维度数：**{lead}/6**',
        '- 逐维两两 κ：' + '、'.join(f'{d} {v:.2f}' for d, v in kappas.items()) + f'；均值 **{kappa_mean:.2f}**',
        '',
    ]

    ok_n = len(raters) >= 20
    ok_lead = lead >= 4
    ok_diff = abs(total_mean) >= 0.3
    ok_ci = (lo > 0) or (hi < 0)
    ok_kappa = kappa_mean >= 0.6
    verdict = 'R2 胜出' if (ok_lead and ok_diff and ok_ci and total_mean > 0 and ok_kappa and ok_n) else (
        'R1 胜出' if (ok_n and ok_kappa and abs(total_mean) >= 0.3 and ok_ci and lead <= 2 and total_mean < 0) else '无显著差异')
    checks = [
        f'样本量 ≥20：{len(raters)} → {"通过" if ok_n else "不通过"}',
        f'胜出方维度领先 ≥4/6：{lead if total_mean > 0 else 6 - lead} → {"通过" if ok_lead else "不通过"}',
        f'总分差 ≥0.3：{abs(total_mean):.2f} → {"通过" if ok_diff else "不通过"}',
        f'95%CI 不含 0：[{lo:+.2f}, {hi:+.2f}] → {"通过" if ok_ci else "不通过"}',
        f'一致性 κ ≥0.6：{kappa_mean:.2f} → {"通过" if ok_kappa else "不通过"}',
    ]
    lines += ['**预登记判据**', ''] + [f'- {c}' for c in checks] + ['', f'**结论：{verdict}**']

    text = '\n'.join(lines)
    print(text)
    if out:
        open(out, 'w', encoding='utf-8').write(text + '\n')
        print(f'\n已写入 {out}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
