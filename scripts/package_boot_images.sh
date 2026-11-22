#!/usr/bin/env bash
set -euo pipefail

work_dir=$(mktemp -d)
trap 'rm -rf -- "$work_dir"' EXIT
cd "$work_dir"

image_prefix="$GITHUB_WORKSPACE/$ANDROID_VERSION-$KERNEL_VERSION.$NAME_SUBLEVEL-$OS_PATCH_LEVEL"
boot_args=(--header_version 4)
if [[ "$ANDROID_VERSION" == android12 ]]; then
  base_url=https://dl.google.com/android/gki
  certified_url="$base_url/gki-certified-boot-android12-5.10-${OS_PATCH_LEVEL}_${REVISION:-r1}.zip"
  fallback_url="$base_url/gki-certified-boot-android12-5.10-2023-01_r1.zip"
  curl_args=(-fsSL --retry 3 --connect-timeout 15 --max-time 180 -o gki-kernel.zip)
  status=0
  curl_exit=0
  status=$(curl "${curl_args[@]}" -w '%{http_code}' "$certified_url") || curl_exit=$?
  if [[ "$curl_exit" -eq 22 && ( "$status" == 404 || "$status" == 410 ) ]]; then
    echo "::warning::Android 12 认证镜像不存在（HTTP $status），使用 2023-01_r1 的 ramdisk"
    curl "${curl_args[@]}" "$fallback_url"
  elif [[ "$curl_exit" -ne 0 ]]; then
    exit "$curl_exit"
  fi
  unzip -q gki-kernel.zip boot-5.10.img
  "$UNPACK_BOOTIMG" --boot_img boot-5.10.img
  boot_args+=(--ramdisk out/ramdisk --os_version 12.0.0 --os_patch_level "$OS_PATCH_LEVEL")
fi

gzip -n -9 -c "$KERNEL_IMAGE_DIR/Image" > Image.gz

pack_image() {
  local kernel="$1" output="$2"
  "$MKBOOTIMG" "${boot_args[@]}" --kernel "$kernel" --output "$output"
  "$AVBTOOL" add_hash_footer --partition_name boot --partition_size $((64 * 1024 * 1024)) \
    --image "$output" --algorithm SHA256_RSA2048 --key "$BOOT_SIGN_KEY_PATH"
}

pack_image "$KERNEL_IMAGE_DIR/Image" "$image_prefix-boot.img"
pack_image Image.gz "$image_prefix-boot-gz.img"
pack_image "$KERNEL_IMAGE_DIR/Image.lz4" "$image_prefix-boot-lz4.img"
