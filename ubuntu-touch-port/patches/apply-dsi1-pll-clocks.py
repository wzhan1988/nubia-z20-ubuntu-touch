#!/usr/bin/env python3
"""NX627J 副屏 DSI1 时钟索引适配（原厂 Android 11 DTB 与 4.14 PLL 驱动差异）。

原厂 DTB 中 sde_dsi1 的 mux_byte_clk1/mux_pixel_clk1 时钟 ID 为 32/35，
而本 4.14 内核 mdss-dsi-pll-7nm 驱动中 PLL1 的 byte/pixel mux 时钟 ID
为 24/27，导致 of_clk_src_onecell_get 报 invalid clock index 32，
dsi_display_clocks_init 失败，副屏 disp_node 始终为空。

改动：把 PLL1 的 32/35 别名到 24/27，并扩展 onecell 表到 36 项。
"""
import sys

path = sys.argv[1]
with open(path) as f:
    src = f.read()
orig = src

anchor_num = "\tint num_clks = ARRAY_SIZE(mdss_dsi_pllcc_7nm);\n"
new_num = (
    "\tint num_clks = ARRAY_SIZE(mdss_dsi_pllcc_7nm);\n"
    "\n"
    "\t/* ut: 原厂 NX627J Android 11 DTB 使用 32/35 作为 PLL1 mux 时钟 */\n"
    "\tif (num_clks < 36)\n"
    "\t\tnum_clks = 36;\n"
)
if new_num not in src:
    if anchor_num not in src:
        print('ANCHOR_NUM_NOT_FOUND', file=sys.stderr)
        sys.exit(1)
    src = src.replace(anchor_num, new_num, 1)

anchor_pll1 = (
    "\t\tfor (i = VCO_CLK_1; i <= PCLK_MUX_1_CLK; i++) {\n"
    "\t\t\tclk = devm_clk_register(&pdev->dev,\n"
    "\t\t\t\t\t\tmdss_dsi_pllcc_7nm[i]);\n"
    "\t\t\tif (IS_ERR(clk)) {\n"
    "\t\t\t\tpr_err(\"clk registration failed for DSI clock:%d\\n\",\n"
    "\t\t\t\t\t\tpll_res->index);\n"
    "\t\t\t\trc = -EINVAL;\n"
    "\t\t\t\tgoto clk_register_fail;\n"
    "\t\t\t}\n"
    "\t\t\tclk_data->clks[i] = clk;\n"
    "\n"
    "\t\t}\n"
    "\n"
    "\t\trc = of_clk_add_provider(pdev->dev.of_node,\n"
    "\t\t\t\tof_clk_src_onecell_get, clk_data);\n"
    "\t}\n"
)
new_pll1 = (
    "\t\tfor (i = VCO_CLK_1; i <= PCLK_MUX_1_CLK; i++) {\n"
    "\t\t\tclk = devm_clk_register(&pdev->dev,\n"
    "\t\t\t\t\t\tmdss_dsi_pllcc_7nm[i]);\n"
    "\t\t\tif (IS_ERR(clk)) {\n"
    "\t\t\t\tpr_err(\"clk registration failed for DSI clock:%d\\n\",\n"
    "\t\t\t\t\t\tpll_res->index);\n"
    "\t\t\t\trc = -EINVAL;\n"
    "\t\t\t\tgoto clk_register_fail;\n"
    "\t\t\t}\n"
    "\t\t\tclk_data->clks[i] = clk;\n"
    "\n"
    "\t\t}\n"
    "\n"
    "\t\t/*\n"
    "\t\t * ut: 原厂 DTB 的 mux_byte_clk1/mux_pixel_clk1 ID 为 32/35，\n"
    "\t\t * 本驱动为 24/27，建立别名，供 devm_clk_get 使用。\n"
    "\t\t */\n"
    "\t\tclk_data->clks[32] = clk_data->clks[BYTECLK_MUX_1_CLK];\n"
    "\t\tclk_data->clks[35] = clk_data->clks[PCLK_MUX_1_CLK];\n"
    "\n"
    "\t\trc = of_clk_add_provider(pdev->dev.of_node,\n"
    "\t\t\t\tof_clk_src_onecell_get, clk_data);\n"
    "\t}\n"
)
if new_pll1 not in src:
    if anchor_pll1 not in src:
        print('ANCHOR_PLL1_NOT_FOUND', file=sys.stderr)
        sys.exit(1)
    src = src.replace(anchor_pll1, new_pll1, 1)

if src == orig:
    print('NO_CHANGE (already patched)')
else:
    with open(path, 'w') as f:
        f.write(src)
    print('PATCHED', path)
