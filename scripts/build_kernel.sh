#!/usr/bin/env bash
set -euo pipefail

echo "编译尝试: $1"
echo "开始时间: $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
echo "内核源码: $REMOTE_BRANCH ($KERNEL_SOURCE_COMMIT)"
echo "实际子版本号: $ACTUAL_SUBLEVEL"
echo "构建后端: $KERNEL_BUILD_BACKEND"
echo "KSU 提交日期: ${KSU_LATEST_COMMIT_DATE:-未知}"
echo "SUSFS 提交日期: ${SUSFS_LATEST_COMMIT_DATE:-未知}"

cd "$KERNEL_ROOT"
set -x

case "$KERNEL_BUILD_BACKEND" in
  legacy)
    LTO=thin BUILD_CONFIG=common/build.config.gki.aarch64 build/build.sh CC="/usr/bin/ccache clang"
    ;;
  kleaf)
    fragment=arch/arm64/configs/ksu.fragment
    args=(--disk_cache="$HOME/.cache/bazel" --config=fast)
    if [[ -s "common/$fragment" ]]; then
      sha256sum "common/$fragment"
      args+=(--defconfig_fragment="//common:$fragment")
    fi
    if [[ "$(printf '%s\n' 6.12 "$KERNEL_VERSION" | sort -V | head -n 1)" == 6.12 ]]; then
      args+=(--lto=none)
    else
      args+=(--lto=thin)
    fi
    tools/bazel build "${args[@]}" //common:kernel_aarch64_dist
    ;;
  *)
    echo "::error::未知的内核构建后端: $KERNEL_BUILD_BACKEND" >&2
    exit 1
    ;;
esac

strings "$KERNEL_IMAGE_DIR/Image" | awk '/Linux version/ {print; found=1} END {exit !found}'

# husky 的 early-init 模块在加载前会校验 module_layout。使用与本次
# 内核源码配套的 arm64 GKI 基准，避免给 CRC 不匹配的 Image 生成刷入包。
if [[ "$KERNEL_VERSION" == 6.1 ]]; then
  abi=common/android/abi_gki_aarch64.stg
  if [[ ! -s "$abi" ]]; then
    echo "::error::缺少用于校验 module_layout CRC 的 GKI 基准 $abi" >&2
    exit 1
  fi
  expected_crc=$(awk '
    /^elf_symbol \{/ { in_symbol=1; name=""; crc="" }
    in_symbol && $1 == "name:" { name=$2 }
    in_symbol && $1 == "crc:" { crc=$2 }
    /^}/ && in_symbol {
      if (name == "\"module_layout\"") print crc
      in_symbol=0
    }
  ' "$abi")
  # Kleaf 的不同版本分别导出 vmlinux.symvers 或包含所有模块的符号表。
  actual_crc=""
  for table in vmlinux.symvers Module.symvers kernel_aarch64_Module.symvers; do
    if [[ -s "$KERNEL_IMAGE_DIR/$table" ]]; then
      actual_crc=$(awk '$2 == "module_layout" && $3 == "vmlinux" {print $1}' "$KERNEL_IMAGE_DIR/$table")
      break
    fi
  done
  crc_pattern='^0[xX][[:xdigit:]]{1,8}$'
  if [[ ! "$expected_crc" =~ $crc_pattern || ! "$actual_crc" =~ $crc_pattern ]]; then
    echo "::error::无法校验 module_layout CRC：GKI 基准=${expected_crc:-缺失}，构建产物=${actual_crc:-缺失}" >&2
    exit 1
  fi
  echo "module_layout CRC: GKI=$expected_crc, $table=$actual_crc"
  if (( expected_crc != actual_crc )); then
    echo "::error::module_layout CRC 与当前 GKI 基准不匹配，停止打包" >&2
    exit 1
  fi
fi
