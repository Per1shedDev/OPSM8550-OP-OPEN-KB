#!/usr/bin/env bash
#
# Selective WildKernels feature backports for the OnePlus Open crDroid 17.0
# (Linux 5.15) profile. Never import the WildKernels OnePlus kernel tree:
# that project explicitly targets OnePlus official/stock-ROM sources.
#
set -euo pipefail

WILDKERNELS_PATCH_REPO="https://github.com/WildKernels/kernel_patches.git"
WILDKERNELS_PATCH_COMMIT="c25b0bc52b1dd533db5152c194eba4b6ce262ce0"

wildkernels_enabled() {
  [[ "${PROFILE_ID:-}" == "sm8550-oneplus-open-crdroid" ]]
}

apply_wildkernels_patch() {
  local patch_file="$1"
  local label="$2"

  if [[ ! -s "$patch_file" ]]; then
    echo "::error::Missing WildKernels patch: $patch_file"
    return 1
  fi
  if git apply --check "$patch_file"; then
    git apply --whitespace=nowarn "$patch_file"
    echo "[wildkernels] Applied $label"
  elif git apply --reverse --check "$patch_file"; then
    echo "[wildkernels] Already present: $label"
  else
    echo "::error::WildKernels patch does not apply cleanly: $label"
    return 1
  fi
}

prepare_wildkernels_patchset() {
  local destination="$1"
  if [[ -d "$destination/.git" ]]; then
    git -C "$destination" fetch --depth=1 origin "$WILDKERNELS_PATCH_COMMIT"
    git -C "$destination" checkout --detach "$WILDKERNELS_PATCH_COMMIT"
  else
    git init -q "$destination"
    git -C "$destination" remote add origin "$WILDKERNELS_PATCH_REPO"
    git -C "$destination" fetch --depth=1 origin "$WILDKERNELS_PATCH_COMMIT"
    git -C "$destination" checkout -q --detach FETCH_HEAD
  fi
  [[ "$(git -C "$destination" rev-parse HEAD)" == "$WILDKERNELS_PATCH_COMMIT" ]]
}

apply_wildkernels_source_patches() {
  wildkernels_enabled || return 0
  local patch_root="${GITHUB_WORKSPACE}/.wildkernels-patches"
  prepare_wildkernels_patchset "$patch_root"

  # These three patches have explicit Android 13 / Linux 5.15 variants.
  # Keep them separate so an upstream context drift fails closed.
  apply_wildkernels_patch "$patch_root/common/bbrv3/0001-net-tcp-backport-BBRv3-to-android13-5.15.patch" "BBRv3 / TCP PLB"
  apply_wildkernels_patch "$patch_root/common/ntsync/ntsync_base.patch" "NTSync core"
  apply_wildkernels_patch "$patch_root/common/ntsync/ntsync_compat_android13-5.15.patch" "NTSync Android 13 / 5.15 compatibility"
  apply_wildkernels_patch "$patch_root/oneplus/0001-misc-oplus-sdp-900ma.patch" "OPLUS SDP 900 mA device-tree support"

  {
    echo "### WildKernels selective backports"
    echo "- Patch source: WildKernels/kernel_patches@$WILDKERNELS_PATCH_COMMIT"
    echo "- Applied: BBRv3/TCP PLB, NTSync, OPLUS SDP 900 mA"
    echo "- Not imported: OnePlus stock-kernel tree, vendor root stack, device-specific scheduler/ML tuning"
  } >> "${GITHUB_STEP_SUMMARY:?}"
}

set_wildkernels_config() {
  local config_file="$1"
  local key="$2"
  local value="$3"
  if ! grep -qE "^(# )?${key}(=| is not set$)" "$config_file"; then
    echo "::error::Requested WildKernels option is absent from this kernel: $key"
    return 1
  fi
  if [[ "$value" == "n" ]]; then
    sed -i -E "s/^(${key}=.*|# ${key} is not set)$/# ${key} is not set/" "$config_file"
  else
    sed -i -E "s/^(${key}=.*|# ${key} is not set)$/${key}=${value}/" "$config_file"
  fi
}

apply_wildkernels_config() {
  local config_file="$1"
  wildkernels_enabled || return 0

  # Networking features are enabled only where the target kernel defines them.
  set_wildkernels_config "$config_file" CONFIG_TCP_CONG_BBR y
  set_wildkernels_config "$config_file" CONFIG_TCP_CONG_BBR3 y
  set_wildkernels_config "$config_file" CONFIG_NET_SCH_CAKE m
  set_wildkernels_config "$config_file" CONFIG_NET_SCH_PIE m
  set_wildkernels_config "$config_file" CONFIG_IP_SET m
  set_wildkernels_config "$config_file" CONFIG_IP6_NF_NAT m
  set_wildkernels_config "$config_file" CONFIG_NETFILTER_XT_TARGET_TTL m
  set_wildkernels_config "$config_file" CONFIG_NETFILTER_XT_TARGET_HL m
  set_wildkernels_config "$config_file" CONFIG_NTSYNC m
}

verify_wildkernels_config() {
  local config_file="$1"
  wildkernels_enabled || return 0
  local key
  for key in CONFIG_TCP_CONG_BBR CONFIG_TCP_CONG_BBR3 CONFIG_NET_SCH_CAKE CONFIG_NET_SCH_PIE CONFIG_IP_SET CONFIG_IP6_NF_NAT CONFIG_NETFILTER_XT_TARGET_TTL CONFIG_NETFILTER_XT_TARGET_HL CONFIG_NTSYNC; do
    grep -qE "^${key}=(y|m)$" "$config_file" || {
      echo "::error::WildKernels feature config did not survive olddefconfig: $key"
      return 1
    }
  done
}
