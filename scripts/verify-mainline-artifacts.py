#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""verify-mainline-artifacts.py — 主线内核配置/产物三表强校验（阻断用）。

移植自 ax1800pro-IMWrt 的三表对账思路，按主线构建模型调整：
  1. 配置层：stage/kernel-config.txt 对照 Config/kernel-config-baseline.txt
     - CONFIG_X=y|m 必须精确匹配；
     - # CONFIG_X is not set 必须未开启；
     - CONFIG_CMDLINE="..." 等字符串必须精确匹配。
     该层是功能契约，不逐项比对工具链能力探测符号（CONFIG_CC_HAS_* 等）。
  2. 内建层：stage/modules/modules.builtin（剥路径与 .ko）对照
     Config/kernel-builtin-baseline.txt，双向精确对账。
  3. 独立层：stage/modules/**/*.ko 文件名对照 Config/kernel-module-baseline.txt，
     双向精确对账。

任意一层不一致即逐条列出并以 exit 1 阻断。
"""
import argparse
import glob
import os
import re
import sys


def read_baseline(name):
    path = os.path.join(os.environ.get('KMOD_DIR', 'Config'), name)
    if not os.path.exists(path):
        raise FileNotFoundError(f'基准表不存在: {path}')
    items = []
    for line in open(path, encoding='utf-8', errors='ignore'):
        s = line.strip()
        if s and not s.startswith('#'):
            items.append(s)
    return items, path


def load_config(path):
    if not os.path.exists(path):
        raise FileNotFoundError(f'内核配置不存在: {path}')
    values = {}
    for line in open(path, encoding='utf-8', errors='ignore'):
        s = line.strip()
        m = re.match(r'^(CONFIG_[A-Za-z0-9_]+)=(.*)$', s)
        if m:
            values[m.group(1)] = m.group(2)
    return values


def verify_config(cfg_path, baseline_dir):
    values = load_config(cfg_path)
    cfg_re = re.compile(r'^(CONFIG_[A-Za-z0-9_]+)=(.*)$')
    norm_re = re.compile(r'^# (CONFIG_[A-Za-z0-9_]+) is not set$')

    required = []
    forbidden = []
    path = os.path.join(baseline_dir, 'kernel-config-baseline.txt')
    if not os.path.exists(path):
        raise FileNotFoundError(f'配置基线不存在: {path}')
    for line in open(path, encoding='utf-8', errors='ignore'):
        s = line.strip()
        if not s or (s.startswith('#') and not norm_re.match(s)):
            continue
        m = norm_re.match(s)
        if m:
            forbidden.append(m.group(1))
            continue
        m = cfg_re.match(s)
        if m:
            required.append((m.group(1), m.group(2)))

    failures = []
    mismatches = []
    for sym, exp in required:
        act = values.get(sym)
        if act != exp:
            if act is None:
                failures.append(f'config:{sym} 缺失（基线 ={exp}，实际未设置）')
            else:
                failures.append(f'config:{sym} 不一致（基线 ={exp}，实际 ={act}）')
            mismatches.append((sym, exp, act))
    forbidden_hit = []
    for sym in forbidden:
        act = values.get(sym)
        if act in ('y', 'm'):
            failures.append(f'config:{sym} 不应开启（基线未开启，实际 ={act}）')
            forbidden_hit.append((sym, act))

    print(f'--- 配置层（功能契约）：基准必需 {len(required)} / 禁止 {len(forbidden)}，当前配置 {len(values)} 项')
    if not failures:
        print('  ✅ 一致')
    else:
        print(f'  ✗ 不一致 {len(failures)}:')
        for x in mismatches:
            sym, exp, act = x
            if act is None:
                print(f'    - {sym}（基线 ={exp}，实际未设置）')
            else:
                print(f'    ~ {sym}（基线 ={exp}，实际 ={act}）')
        for sym, act in forbidden_hit:
            print(f'    + {sym}（基线未开启，实际 ={act}）')
    return failures, len(required), len(forbidden)


def normalize_builtin(name):
    s = os.path.basename(name.strip())
    if s.endswith('.ko'):
        s = s[:-3]
    return s


def actual_builtin(modules_dir):
    path = os.path.join(modules_dir, 'modules.builtin')
    if not os.path.exists(path):
        raise FileNotFoundError(f'缺少产物 modules.builtin: {path}')
    out = set()
    for line in open(path, encoding='utf-8', errors='ignore'):
        s = line.strip()
        if s:
            out.add(normalize_builtin(s))
    return out


def actual_modules(modules_dir):
    out = set()
    for p in glob.glob(os.path.join(modules_dir, '**', '*.ko'), recursive=True):
        out.add(os.path.basename(p))
    return out


def diff_table(title, baseline, current):
    extra = sorted(current - baseline)
    missing = sorted(baseline - current)
    print(f'--- {title}：基准 {len(baseline)} / 当前 {len(current)}')
    if not extra and not missing:
        print('  ✅ 一致')
        return []
    failures = []
    if extra:
        print(f'  + 多余（当前有、基准无）{len(extra)}:')
        for x in extra:
            print(f'    + {x}')
            failures.append(f'{title}:+{x}')
    if missing:
        print(f'  - 缺失（基准有、当前无）{len(missing)}:')
        for x in missing:
            print(f'    - {x}')
            failures.append(f'{title}:-{x}')
    return failures


def main():
    ap = argparse.ArgumentParser(description='主线内核配置/产物三表强校验')
    ap.add_argument('--config', default=os.environ.get('KMOD_CFG', 'stage/kernel-config.txt'))
    ap.add_argument('--stage', default=os.environ.get('KMOD_OUT', 'stage'))
    ap.add_argument('--modules-dir', default=None,
                    help='模块安装目录（默认 <stage>/modules）')
    ap.add_argument('--baseline', default=os.environ.get('KMOD_DIR', 'Config'))
    ap.add_argument('--config-only', action='store_true', help='只校验配置层（prepare 阶段用）')
    args = ap.parse_args()

    os.environ['KMOD_DIR'] = args.baseline
    failures = []

    cfail, _, _ = verify_config(args.config, args.baseline)
    failures += cfail
    if not args.config_only:
        modules_dir = args.modules_dir or os.path.join(args.stage, 'modules')
        builtin_base, bp = read_baseline('kernel-builtin-baseline.txt')
        module_base, mp = read_baseline('kernel-module-baseline.txt')
        builtin_base = {normalize_builtin(x) for x in builtin_base}
        module_base = {os.path.basename(x) for x in module_base}

        overlap = sorted(builtin_base & {x[:-3] if x.endswith('.ko') else x for x in module_base})
        if overlap:
            failures += [f'baseline-overlap:{x}' for x in overlap]
            print(f'ERROR: 内建/独立基准表重叠 {len(overlap)} 项: {overlap}')

        cur_builtin = actual_builtin(modules_dir)
        cur_modules = actual_modules(modules_dir)

        failures += diff_table('内建层 (=y modules.builtin)', builtin_base, cur_builtin)
        failures += diff_table('独立层 (=m .ko)', module_base, cur_modules)

    if failures:
        print(f'\n校验失败: 共 {len(failures)} 处不一致')
        sys.exit(1)

    if args.config_only:
        print('\n配置层校验通过：最终 .config 满足功能契约基线。')
    else:
        print('\n三表校验通过：配置契约、modules.builtin 与 .ko 清单全部一致。')


if __name__ == '__main__':
    main()
