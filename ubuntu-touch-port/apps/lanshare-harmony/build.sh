#!/bin/bash
# 编译并安装鸿蒙端到已连接的手机
# 前置：DevEco Studio 对该工程执行过一次「自动签名」（生成 build-profile.json5 里的 signingConfigs）
set -euo pipefail
cd "$(dirname "$0")"

DEVECO=/Applications/DevEco-Studio.app
export DEVECO_SDK_HOME="$DEVECO/Contents/sdk"
export PATH="$DEVECO/Contents/tools/node/bin:$PATH"
HDC="$DEVECO/Contents/sdk/default/openharmony/toolchains/hdc"

echo "==> 编译 hap"
node "$DEVECO/Contents/tools/hvigor/bin/hvigorw.js" \
  --mode module -p product=default -p module=entry@default \
  assembleHap --no-daemon

HAP=$(find entry/build -name "*-signed.hap" | head -1)
if [ -z "$HAP" ]; then
  HAP=$(find entry/build -name "*.hap" | head -1)
fi
echo "==> 产物：$HAP"

echo "==> 安装"
"$HDC" install -r "$HAP"

echo "==> 启动"
"$HDC" shell aa start -a EntryAbility -b com.example.lanshare
echo "完成"
