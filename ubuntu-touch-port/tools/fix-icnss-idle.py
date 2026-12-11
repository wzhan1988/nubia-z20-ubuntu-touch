#!/usr/bin/env python3
"""给 4.14.83 icnss 补导出 idle_shutdown/idle_restart 桩函数。

qcacld-3.0（移植自 4.14.117）会调用 icnss_idle_shutdown/icnss_idle_restart，
而 4.14.83 的 icnss 不提供。这里补两个返回 -EINVAL 的桩并导出。
"""
import sys

tree = sys.argv[1] if len(sys.argv) > 1 else "."

# 1) icnss.c 实现
p = tree + "/drivers/soc/qcom/icnss.c"
s = open(p).read()
if "icnss_idle_shutdown" not in s:
    anchor = "EXPORT_SYMBOL(icnss_unregister_driver);"
    add = anchor + """

/*
 * qcacld-3.0（移植自 4.14.117）会调用这两个接口；本 4.14.83 的 icnss
 * 没有 idle restart 支持，返回 -EINVAL，由驱动按失败处理。
 */
int icnss_idle_shutdown(struct device *dev)
{
	return -EINVAL;
}
EXPORT_SYMBOL(icnss_idle_shutdown);

int icnss_idle_restart(struct device *dev)
{
	return -EINVAL;
}
EXPORT_SYMBOL(icnss_idle_restart);
"""
    if s.count(anchor) != 1:
        raise SystemExit("icnss.c anchor count != 1")
    open(p, "w").write(s.replace(anchor, add, 1))
    print("patched c")
else:
    print("c already patched")

# 2) icnss.h 声明
q = tree + "/include/soc/qcom/icnss.h"
t = open(q).read()
if "icnss_idle_shutdown" not in t:
    anchor2 = "extern int icnss_unregister_driver(struct icnss_driver_ops *ops);"
    add2 = anchor2 + "\nint icnss_idle_shutdown(struct device *dev);\nint icnss_idle_restart(struct device *dev);"
    if t.count(anchor2) != 1:
        raise SystemExit("icnss.h anchor count != 1")
    open(q, "w").write(t.replace(anchor2, add2, 1))
    print("patched h")
else:
    print("h already patched")
