/*
 * 兼容桩：Ubuntu 24.04 自带的 Mir 2.14 头文件缺少
 * mir/graphics/display_configuration_observer.h（2.15+ 才有）。
 *
 * qtmir 的 PersistDisplayConfig 只用于按 EDID 持久化显示配置，与
 * Z20 的 Nubia 单屏补丁无关，因此这里提供最小实现：保留类与符号，
 * 但不注册 observer、不包裹显示策略。
 */

#include "persist_display_config.h"

struct miral::PersistDisplayConfig::Self
{
};

miral::PersistDisplayConfig::PersistDisplayConfig(
        std::shared_ptr<DisplayConfigurationStorage> const&,
        DisplayConfigurationPolicyWrapper const&) :
    self{std::make_shared<Self>()}
{
}

miral::PersistDisplayConfig::~PersistDisplayConfig() = default;

miral::PersistDisplayConfig::PersistDisplayConfig(PersistDisplayConfig const&) = default;

auto miral::PersistDisplayConfig::operator=(PersistDisplayConfig const&) -> PersistDisplayConfig& = default;

void miral::PersistDisplayConfig::operator()(mir::Server&)
{
}
