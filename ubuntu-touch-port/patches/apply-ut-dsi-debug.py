#!/usr/bin/env python3
"""Insert ut-dbg prints into the DSI PLL / splash path (idempotent)."""
import sys
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()

EDITS = [
    (
        "drivers/clk/qcom/mdss/mdss-dsi-pll-7nm.c",
        '''\tpr_debug("ndx=%d, rate=%lu\\n", rsc->index, rate);''',
        '''\tpr_info("ut-dbg: pll%d set_rate=%lu entry status=%08x\\n",
\t\trsc->index, rate,
\t\tMDSS_PLL_REG_R(rsc->pll_base, PLL_COMMON_STATUS_ONE));

\tpr_debug("ndx=%d, rate=%lu\\n", rsc->index, rate);''',
    ),
    (
        "drivers/clk/qcom/mdss/mdss-dsi-pll-7nm.c",
        '''static int dsi_pll_enable(struct dsi_pll_vco_clk *vco)
{
\tint rc;
\tstruct mdss_pll_resources *rsc = vco->priv;

\tdsi_pll_enable_pll_bias(rsc);''',
        '''static int dsi_pll_enable(struct dsi_pll_vco_clk *vco)
{
\tint rc;
\tstruct mdss_pll_resources *rsc = vco->priv;

\tpr_info("ut-dbg: pll%d enable entry status=%08x pll_on=%d handoff=%d\\n",
\t\trsc->index,
\t\tMDSS_PLL_REG_R(rsc->pll_base, PLL_COMMON_STATUS_ONE),
\t\trsc->pll_on, rsc->handoff_resources);

\tdsi_pll_enable_pll_bias(rsc);''',
    ),
    (
        "drivers/clk/qcom/mdss/mdss-dsi-pll-7nm.c",
        '''\t\tpr_err("PLL(%d) lock failed\\n", rsc->index);
\t\tgoto error;''',
        '''\t\tpr_err("PLL(%d) lock failed\\n", rsc->index);
\t\tpr_info("ut-dbg: pll%d after start status=%08x\\n",
\t\t\trsc->index,
\t\t\tMDSS_PLL_REG_R(rsc->pll_base, PLL_COMMON_STATUS_ONE));
\t\tgoto error;''',
    ),
    (
        "drivers/gpu/drm/msm/dsi-staging/dsi_ctrl_hw_2_2.c",
        '''\treg = DSI_R32(ctrl, DSI_SCRATCH_REGISTER_1);
\treturn reg == 0x1 ? true : false;''',
        '''\treg = DSI_R32(ctrl, DSI_SCRATCH_REGISTER_1);
\tpr_info("ut-dbg: DSI_SCRATCH_REGISTER_1=%08x\\n", reg);
\treturn reg == 0x1 ? true : false;''',
    ),
    (
        "drivers/gpu/drm/msm/dsi-staging/dsi_display.c",
        '''\tdisplay->is_cont_splash_enabled =
\t\tdsi_display_get_cont_splash_status(display);
\tif (!display->is_cont_splash_enabled) {''',
        '''\tdisplay->is_cont_splash_enabled =
\t\tdsi_display_get_cont_splash_status(display);
\tpr_info("ut-dbg: cont_splash_enabled=%d\\n",
\t\tdisplay->is_cont_splash_enabled);
\tif (!display->is_cont_splash_enabled) {''',
    ),
    (
        "drivers/clk/qcom/mdss/mdss-pll.c",
        '''\t\trc = mdss_pll_util_resource_enable(pll_res, enable);
\t\tif (rc)''',
        '''\t\trc = mdss_pll_util_resource_enable(pll_res, enable);
\t\tpr_info("ut-dbg: pll%d resource_enable=%d rc=%d\\n",
\t\t\tpll_res->index, enable, rc);
\t\tif (rc)''',
    ),
]

for rel, old, new in EDITS:
    p = root / rel
    text = p.read_text()
    if new in text:
        print(f"skip (already patched): {rel}")
        continue
    n = text.count(old)
    if n != 1:
        raise SystemExit(f"anchor count={n} in {rel}, refusing")
    p.write_text(text.replace(old, new, 1))
    print(f"patched: {rel}")
