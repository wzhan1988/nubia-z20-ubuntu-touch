/*
 * z20-operator-name.c — 把 oFono 的 D-Bus 输出中的运营商名称映射为国内中文名
 *
 * 通过 LD_PRELOAD 注入 ofonod，钩住 dbus_message_iter_append_basic：
 * 当追加的字符串恰好是映射表内的运营商名称时，替换为中文名。
 * 只影响 D-Bus 消息里的显示名称，不改变 ofono 内部逻辑、不碰 rild/插件。
 *
 * 编译：gcc -shared -fPIC -O2 -o libz20-operator-name.so z20-operator-name.c
 */

#define _GNU_SOURCE

#include <dlfcn.h>
#include <stddef.h>
#include <string.h>

/* 不依赖 libdbus 头文件：只需常量 's' 与不透明指针 */
#define Z20_DBUS_TYPE_STRING 's'

typedef unsigned int dbus_bool_t;
typedef struct DBusMessageIter DBusMessageIter;

typedef dbus_bool_t (*append_basic_fn)(DBusMessageIter *iter, int type,
				       const void *value);

static append_basic_fn real_append_basic;

struct z20_name_map {
	const char *from;
	const char *to;
};

static const struct z20_name_map z20_name_map[] = {
	{ "CMCC", "中国移动" },
	{ "CHINA MOBILE", "中国移动" },
	{ "CU", "中国联通" },
	{ "CUCC", "中国联通" },
	{ "CHINA UNICOM", "中国联通" },
	{ "CHN-UNICOM", "中国联通" },
	{ "CT", "中国电信" },
	{ "CTCC", "中国电信" },
	{ "CHINA TELECOM", "中国电信" },
	{ "CHN-CT", "中国电信" },
};

static const char *z20_map_name(const char *name)
{
	size_t i;

	for (i = 0; i < sizeof(z20_name_map) / sizeof(z20_name_map[0]); i++) {
		if (strcmp(name, z20_name_map[i].from) == 0)
			return z20_name_map[i].to;
	}

	return name;
}

dbus_bool_t dbus_message_iter_append_basic(DBusMessageIter *iter, int type,
					   const void *value)
{
	if (real_append_basic == NULL)
		real_append_basic = (append_basic_fn)
			dlsym(RTLD_NEXT, "dbus_message_iter_append_basic");

	if (real_append_basic == NULL)
		return 0;

	if (type == Z20_DBUS_TYPE_STRING && value != NULL) {
		const char *str = *(const char * const *) value;
		const char *mapped;

		if (str != NULL) {
			mapped = z20_map_name(str);
			if (mapped != str) {
				const char *replacement = mapped;

				return real_append_basic(iter, type,
							 &replacement);
			}
		}
	}

	return real_append_basic(iter, type, value);
}
