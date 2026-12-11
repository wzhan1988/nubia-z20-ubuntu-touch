#!/usr/bin/env python3
"""NX627J 副屏 DSI 注册修复 + 诊断（原厂 4.14.83 树 dsi_display.c）。

现象：sde_dsi1 组件已 bind，但 display->disp_node 为 NULL，导致
dsi_display_get_num_of_displays() 只返回 1，DRM 只有 DSI-1 连接器，
副屏没有 backlight/connector。

改动：
1. 在 probe 中打印 label/count/boot_disp 状态，便于定位未匹配原因。
2. 原匹配逻辑未选中任何节点时，按 qcom,display-type 强制选择
   qcom,dsi-display-list 中的第一个匹配节点（副屏面板）。
3. 若副屏初始化失败，清空 disp_node 但仍 component_add，保证主屏
   DRM 能正常 bind，不会因为副屏失败而黑屏。
"""
import sys

path = sys.argv[1]
with open(path) as f:
    src = f.read()
orig = src

# 1) count 诊断
anchor_count = "count = of_count_phandle_with_args(node, disp_list,  NULL);\n"
diag_count = anchor_count + (
    '\tpr_err("[dsi-probe] %s label=%s count=%d boot_en=%d boot_name=%s\\n",\n'
    '\t       node->full_name, dsi_type, count,\n'
    '\t       boot_disp->boot_disp_en, boot_disp->name);\n'
)
if diag_count not in src:
    if anchor_count not in src:
        print('ANCHOR_COUNT_NOT_FOUND', file=sys.stderr)
        sys.exit(1)
    src = src.replace(anchor_count, diag_count, 1)

# 2) 每个候选节点诊断
anchor_type = (
    "\t\tdisp_type = of_get_property(np, \"qcom,display-type\", NULL);\n"
    "\t\tif (!disp_type) {\n"
    "\t\t\tpr_err(\"display type not defined for %s\\n\", name);\n"
    "\t\t\tcontinue;\n"
    "\t\t}\n"
)
diag_type = anchor_type + (
    '\t\tpr_err("[dsi-probe] %s i=%d name=%s type=%s active=%d\\n",\n'
    '\t\t       dsi_type, i, name, disp_type,\n'
    '\t\t       of_property_read_bool(np, disp_active));\n'
)
if diag_type not in src:
    if anchor_type not in src:
        print('ANCHOR_TYPE_NOT_FOUND', file=sys.stderr)
        sys.exit(1)
    src = src.replace(anchor_type, diag_type, 1)

# 3) 兜底选择
anchor_after_loop = (
    "\t}\n"
    "\n"
    "\tboot_disp->node = pdev->dev.of_node;\n"
)
fallback = (
    "\t}\n"
    "\n"
    "\tif (!disp_node) {\n"
    "\t\t/* ut: 原厂 boot 参数/active 匹配失败时，按 display-type 兜底 */\n"
    "\t\tfor (i = 0; i < count; i++) {\n"
    "\t\t\tstruct device_node *np;\n"
    "\t\t\tconst char *fname, *ftype;\n"
    "\n"
    "\t\t\tnp = of_parse_phandle(node, disp_list, i);\n"
    "\t\t\tif (!np)\n"
    "\t\t\t\tcontinue;\n"
    "\t\t\tfname = of_get_property(np, \"label\", NULL);\n"
    "\t\t\tftype = of_get_property(np, \"qcom,display-type\", NULL);\n"
    "\t\t\tif (fname && ftype && !strcmp(dsi_type, ftype)) {\n"
    "\t\t\t\tdisp_node = np;\n"
    "\t\t\t\tname = fname;\n"
    "\t\t\t\tpr_err(\"[dsi-probe-fallback] %s selected %s\\n\",\n"
    "\t\t\t\t       dsi_type, fname);\n"
    "#ifdef CONFIG_NUBIA_LCD_DISP_PREFERENCE\n"
    "\t\t\t\tnubia_set_dsi_ctrl(display, dsi_type);\n"
    "#endif\n"
    "\t\t\t\tbreak;\n"
    "\t\t\t}\n"
    "\t\t\tof_node_put(np);\n"
    "\t\t}\n"
    "\t}\n"
    "\n"
    "\tboot_disp->node = pdev->dev.of_node;\n"
)
if fallback not in src:
    if anchor_after_loop not in src:
        print('ANCHOR_LOOP_END_NOT_FOUND', file=sys.stderr)
        sys.exit(1)
    src = src.replace(anchor_after_loop, fallback, 1)

# 4) 初始化失败保护：仍添加 component，让主屏 DRM 正常 bind
anchor_init = (
    "\t/* initialize display in firmware callback */\n"
    "\tif (!firm_req) {\n"
    "\t\trc = dsi_display_init(display);\n"
    "\t\tif (rc)\n"
    "\t\t\tgoto end;\n"
    "\t\t\n"
    "\t}\n"
)
safe_init = (
    "\t/* initialize display in firmware callback */\n"
    "\tif (!firm_req) {\n"
    "\t\trc = dsi_display_init(display);\n"
    "\t\tif (rc) {\n"
    "\t\t\tpr_err(\"[dsi-probe] %s init failed rc=%d, keep no-op component\\n\",\n"
    "\t\t\t       dsi_type, rc);\n"
    "\t\t\tdisplay->disp_node = NULL;\n"
    "\t\t\trc = 0;\n"
    "\t\t\tif (component_add(&pdev->dev, &dsi_display_comp_ops))\n"
    "\t\t\t\tpr_err(\"[dsi-probe] fallback component_add failed\\n\");\n"
    "\t\t}\n"
    "\t}\n"
)
if safe_init not in src:
    if anchor_init not in src:
        print('ANCHOR_INIT_NOT_FOUND', file=sys.stderr)
        sys.exit(1)
    src = src.replace(anchor_init, safe_init, 1)

if src == orig:
    print('NO_CHANGE (already patched)')
else:
    with open(path, 'w') as f:
        f.write(src)
    print('PATCHED', path)
