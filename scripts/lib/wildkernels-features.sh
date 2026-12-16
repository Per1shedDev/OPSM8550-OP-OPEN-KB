#!/usr/bin/env bash
#
# Selective WildKernels feature backports for the OnePlus Open crDroid 17.0
# (Linux 5.15) profile. Never import the WildKernels OnePlus kernel tree:
# that project explicitly targets OnePlus official/stock-ROM sources.
#
set -euo pipefail

WILDKERNELS_PATCH_REPO="https://github.com/WildKernels/kernel_patches.git"
WILDKERNELS_PATCH_COMMIT="c25b0bc52b1dd533db5152c194eba4b6ce262ce0"
BBG_REPO="https://github.com/vc-teahouse/Baseband-guard.git"
BBG_COMMIT="48d9fdea643bcb41d204541400e9d8656b97a54f"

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

register_wildkernels_bbg() {
  grep -qF 'source "security/baseband-guard/Kconfig"' security/Kconfig || {
    python3 - <<'PY'
from pathlib import Path
p = Path("security/Kconfig")
s = p.read_text()
needle = "endmenu"
i = s.rfind(needle)
if i < 0:
    raise SystemExit("security/Kconfig has no endmenu insertion point")
s = s[:i] + 'source "security/baseband-guard/Kconfig"\n\n' + s[i:]
p.write_text(s)
PY
  }
  grep -qF 'obj-$(CONFIG_BBG) += baseband-guard/' security/Makefile || \
    printf '\nobj-$(CONFIG_BBG) += baseband-guard/\n' >> security/Makefile
}

install_wildkernels_bbg() {
  wildkernels_enabled || return 0
  local bbg_dir="security/baseband-guard"

  if [[ ! -d "$bbg_dir/.git" ]]; then
    git clone --depth=1 "$BBG_REPO" "$bbg_dir"
  fi
  git -C "$bbg_dir" fetch --depth=1 origin "$BBG_COMMIT"
  git -C "$bbg_dir" checkout -q --detach "$BBG_COMMIT"
  [[ "$(git -C "$bbg_dir" rev-parse HEAD)" == "$BBG_COMMIT" ]]

  # The upstream Makefile tries to unshallow itself during Kbuild. The exact
  # commit is already pinned; remove that network operation so compilation is
  # deterministic and can proceed without fetching more history.
  sed -i '/fetch --unshallow/d' "$bbg_dir/Makefile"

  register_wildkernels_bbg

  {
    echo "- BBG source: vc-teahouse/Baseband-guard@$BBG_COMMIT"
    echo "- BBG boot/recovery protection switches remain disabled by default"
  } >> "${GITHUB_STEP_SUMMARY:?}"
}

apply_wildkernels_source_patches() {
  wildkernels_enabled || return 0
  local patch_root="${GITHUB_WORKSPACE}/.wildkernels-patches"
  prepare_wildkernels_patchset "$patch_root"
  install_wildkernels_bbg

  # These three patches have explicit Android 13 / Linux 5.15 variants.
  # Keep them separate so an upstream context drift fails closed.
  apply_wildkernels_patch "$patch_root/common/bbrv3/0001-net-tcp-backport-BBRv3-to-android13-5.15-lts.patch" "BBRv3 / TCP PLB"
  apply_wildkernels_patch "$patch_root/common/ntsync/ntsync_base.patch" "NTSync core"
  apply_wildkernels_patch "$patch_root/common/ntsync/ntsync_compat_android13-5.15.patch" "NTSync Android 13 / 5.15 compatibility"
  apply_wildkernels_patch "$patch_root/oneplus/0001-misc-oplus-sdp-900ma.patch" "OPLUS SDP 900 mA device-tree support"
  apply_wildkernels_patch "$patch_root/common/IPv6_NAT_FIX.patch" "IPv6 NAT compatibility"
  apply_wildkernels_patch "$patch_root/common/unicode_bypass_fix_6.1-.patch" "Unicode path bypass fix (pre-6.1)"
  apply_wildkernels_patch "$patch_root/common/droidspaces/fix_sysvipc_kabi_6_7_8.patch" "Droidspaces SYSVIPC GKI ABI padding"

  # Performance patches are individually optional: source drift must not
  # silently turn into a partially applied hunk or block the core port.
  local optional_patch
  for optional_patch in \
    common/adjust_cpu_scan_order.patch \
    common/clear_page_16bytes_align.patch \
    common/disable_cache_hot_buddy.patch \
    common/f2fs_enlarge_min_fsync_blocks.patch \
    common/f2fs_reduce_congestion.patch \
    common/increase_ext4_default_commit_age.patch \
    common/increase_sk_mem_packets.patch \
    common/mem_opt_prefetch.patch \
    common/optimise_memcmp.patch \
    common/optimized_mem_operations.patch \
    common/reduce_cache_pressure.patch \
    common/reduce_freeze_timeout.patch \
    common/reduce_gc_thread_sleep_time.patch \
    common/reduce_pci_pme_wakeups.patch \
    common/silence_irq_cpu_logspam.patch \
    common/silence_system_logspam.patch \
    common/use_unlikely_wrap_cpufreq.patch \
    common/force_tcp_nodelay.patch; do
    if git apply --check "$patch_root/$optional_patch" >/dev/null 2>&1; then
      git apply --whitespace=nowarn "$patch_root/$optional_patch"
      echo "[wildkernels] Applied optional $optional_patch"
    elif git apply --reverse --check "$patch_root/$optional_patch" >/dev/null 2>&1; then
      echo "[wildkernels] Already present: $optional_patch"
    else
      echo "::warning::Skipped incompatible optional optimization: $optional_patch"
    fi
  done

  {
    echo "### WildKernels selective backports"
    echo "- Patch source: WildKernels/kernel_patches@$WILDKERNELS_PATCH_COMMIT"
    echo "- Applied: BBRv3/TCP PLB, NTSync, OPLUS SDP 900 mA, IPv6 NAT fix, Unicode fix, Droidspaces 5.15 SYSVIPC kABI backport (POSIX_MQUEUE padding is inapplicable)"
    echo "- Optional optimizations are applied only when their patches match this exact crDroid source"
    echo "- Not imported: OnePlus stock-kernel tree, vendor root stack, MGLO/ML-guided compiler profile"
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

apply_wildkernels_prerequisite_config() {
  local config_file="$1"
  wildkernels_enabled || return 0
  # BBR symbols live under TCP_CONG_ADVANCED. IPC_NS is nested under
  # NAMESPACES and requires SYSVIPC or POSIX_MQUEUE. IPv6 NAT requires INET,
  # IPV6, NETFILTER, IPv6 iptables, conntrack, and NETFILTER_ADVANCED.
  # Materialize all parent symbols before feature checks.
  set_wildkernels_config "$config_file" CONFIG_INET y
  set_wildkernels_config "$config_file" CONFIG_IPV6 y
  set_wildkernels_config "$config_file" CONFIG_NETFILTER y
  set_wildkernels_config "$config_file" CONFIG_NAMESPACES y
  set_wildkernels_config "$config_file" CONFIG_SYSVIPC y
  set_wildkernels_config "$config_file" CONFIG_POSIX_MQUEUE y
  set_wildkernels_config "$config_file" CONFIG_TCP_CONG_ADVANCED y
  # IP_SET is a menuconfig parent for HASH_IP/HASH_NET. Enable it before
  # olddefconfig so those child symbols exist when the feature writer runs.
  set_wildkernels_config "$config_file" CONFIG_IP_SET y
  set_wildkernels_config "$config_file" CONFIG_IP6_NF_IPTABLES y
  set_wildkernels_config "$config_file" CONFIG_NF_CONNTRACK y
  set_wildkernels_config "$config_file" CONFIG_NETFILTER_ADVANCED y
  set_wildkernels_config "$config_file" CONFIG_IP6_NF_NAT y
}

apply_wildkernels_config() {
  local config_file="$1"
  wildkernels_enabled || return 0

  # Networking features are enabled only where the target kernel defines them.
  set_wildkernels_config "$config_file" CONFIG_TCP_CONG_ADVANCED y
  set_wildkernels_config "$config_file" CONFIG_TCP_CONG_BBR y
  set_wildkernels_config "$config_file" CONFIG_TCP_CONG_BBR3 y
  # Build these into vmlinux rather than modules: Android does not reliably
  # package/load the optional modules for this device profile.
  set_wildkernels_config "$config_file" CONFIG_NET_SCH_CAKE y
  set_wildkernels_config "$config_file" CONFIG_NET_SCH_PIE y
  set_wildkernels_config "$config_file" CONFIG_IP_SET m
  set_wildkernels_config "$config_file" CONFIG_IP6_NF_NAT y
  set_wildkernels_config "$config_file" CONFIG_NETFILTER_XT_TARGET_HL m
  # NTSync must be built in; the current AnyKernel packaging does not ship
  # this optional module into vendor_dlkm/system_dlkm.
  set_wildkernels_config "$config_file" CONFIG_NTSYNC y
  set_wildkernels_config "$config_file" CONFIG_BBG y
  set_wildkernels_config "$config_file" CONFIG_OPLUS_SDP_900MA y
  set_wildkernels_config "$config_file" CONFIG_LTO_CLANG_THIN y
  set_wildkernels_config "$config_file" CONFIG_LTO_CLANG y

  # Battery/latency foundation for this heterogeneous SM8550 platform.
  # EAS is already implemented by the target 5.15 scheduler and its Qualcomm
  # CPUFreq driver registers Energy Models from the CPU OPP tables. Keep the
  # scheduler, EM, uclamp, and schedutil prerequisites explicitly enabled.
  set_wildkernels_config "$config_file" CONFIG_ENERGY_MODEL y
  set_wildkernels_config "$config_file" CONFIG_UCLAMP_TASK y
  set_wildkernels_config "$config_file" CONFIG_UCLAMP_TASK_GROUP y
  set_wildkernels_config "$config_file" CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL y
  set_wildkernels_config "$config_file" CONFIG_CPU_FREQ_GOV_SCHEDUTIL y
  set_wildkernels_config "$config_file" CONFIG_CPU_IDLE y
  set_wildkernels_config "$config_file" CONFIG_CPU_IDLE_GOV_MENU y
  set_wildkernels_config "$config_file" CONFIG_CPU_IDLE_GOV_TEO y
  set_wildkernels_config "$config_file" CONFIG_NO_HZ y

  # PSI exposes CPU, memory, and I/O stall information through procfs.
  # Enable the kernel interface without changing Android LMKD policy.
  set_wildkernels_config "$config_file" CONFIG_PSI y

  # Keep the stock Android LSM order and append BBG rather than replacing
  # SELinux, integrity, or other enabled LSMs.
  if grep -q '^CONFIG_LSM="' "$config_file"; then
    if ! grep '^CONFIG_LSM="' "$config_file" | grep -q 'baseband_guard'; then
      sed -i '/^CONFIG_LSM="/s/"$/,baseband_guard"/' "$config_file"
    fi
  else
    echo "::error::CONFIG_LSM string is missing; cannot register Baseband Guard safely."
    return 1
  fi

  # Droidspaces GKI-safe baseline. The upstream POSIX_MQUEUE padding patch
  # targets kernels <=5.10 and expects user_struct.mq_bytes; this 5.15 tree
  # already has reserved KABI slots and no mq_bytes field, so do not apply it.
  # CPU/PID cgroup limits are excluded because their ABI changes are unbackported.
  for key in CONFIG_SYSVIPC CONFIG_POSIX_MQUEUE CONFIG_IPC_NS CONFIG_PID_NS \
    CONFIG_DEVTMPFS CONFIG_NETFILTER_XT_MATCH_ADDRTYPE CONFIG_USER_NS \
    CONFIG_IP6_NF_NAT CONFIG_IP6_NF_TARGET_MASQUERADE CONFIG_MACVLAN \
    CONFIG_IP_SET CONFIG_IP_SET_HASH_IP CONFIG_IP_SET_HASH_NET \
    CONFIG_NETFILTER_XT_SET CONFIG_TMPFS_POSIX_ACL CONFIG_BBG CONFIG_OPLUS_SDP_900MA CONFIG_LTO_CLANG CONFIG_LTO_CLANG_THIN; do
    set_wildkernels_config "$config_file" "$key" y
  done
}

verify_wildkernels_power_source() {
  wildkernels_enabled || return 0

  # Fail closed if an upstream rebase removes the actual EAS/EM path.
  # Kconfig alone cannot make EAS operational: Qualcomm CPUFreq must register
  # an Energy Model from OPP data, and the scheduler must consume that model.
  grep -qE 'register_em[[:space:]]*=[[:space:]]*cpufreq_register_em_with_opp' \
    drivers/cpufreq/qcom-cpufreq-hw.c || {
      echo "::error::Qualcomm CPUFreq Energy Model registration hook is missing."
      return 1
    }
  grep -q 'em_dev_register_perf_domain' drivers/opp/of.c || {
    echo "::error::OPP Energy Model registration implementation is missing."
    return 1
  }
  grep -q 'em_cpu_get' kernel/sched/topology.c || {
    echo "::error::Scheduler Energy Model lookup is missing."
    return 1
  }
  grep -q 'find_energy_efficient_cpu' kernel/sched/fair.c || {
    echo "::error::EAS task-placement implementation is missing."
    return 1
  }

  {
    echo "### Battery and responsiveness foundation"
    echo "- EAS + Energy Model: enabled and source-verified (Qualcomm CPUFreq OPP registration)"
    echo "- uclamp: task and cgroup support enabled"
    echo "- CPUFreq: schedutil selected as the default governor"
    echo "- CPU idle: generic menu/TEO governors and NO_HZ retained"
    echo "- Runtime EAS activation still requires valid CPU OPP/EM data, asymmetric capacity domains, and frequency-invariant load tracking"
    echo "- Qualcomm WALT, QCOM LPM, GPU clock, memory-bandwidth/latency, and interconnect vendor drivers, and ZRAM module layout are preserved; no fixed frequency, voltage, or thermal policy overrides added"
  } >> "${GITHUB_STEP_SUMMARY:?}"
}

verify_wildkernels_config() {
  local config_file="$1"
  wildkernels_enabled || return 0
  local key
  grep '^CONFIG_LSM="' "$config_file" | grep -q 'baseband_guard' || {
    echo "::error::Baseband Guard is not registered in CONFIG_LSM."
    return 1
  }
  for key in CONFIG_TCP_CONG_ADVANCED CONFIG_TCP_CONG_BBR CONFIG_TCP_CONG_BBR3 CONFIG_NET_SCH_CAKE CONFIG_NET_SCH_PIE CONFIG_IP_SET CONFIG_IP6_NF_NAT CONFIG_NETFILTER_XT_TARGET_HL CONFIG_NTSYNC CONFIG_NAMESPACES CONFIG_SYSVIPC CONFIG_POSIX_MQUEUE CONFIG_IPC_NS CONFIG_PID_NS CONFIG_DEVTMPFS CONFIG_NETFILTER_XT_MATCH_ADDRTYPE CONFIG_USER_NS CONFIG_IP6_NF_TARGET_MASQUERADE CONFIG_MACVLAN CONFIG_IP_SET CONFIG_IP_SET_HASH_IP CONFIG_IP_SET_HASH_NET CONFIG_NETFILTER_XT_SET CONFIG_TMPFS_POSIX_ACL CONFIG_BBG CONFIG_OPLUS_SDP_900MA CONFIG_LTO_CLANG CONFIG_LTO_CLANG_THIN; do
    grep -qE "^${key}=(y|m)$" "$config_file" || {
      echo "::error::WildKernels feature config did not survive olddefconfig: $key"
      return 1
    }
  done

  # Preserve the device's existing power-management modules and reclaim
  # support. Keep their upstream y/m choices: the ROM's DLKM packaging owns
  # their delivery and load order, so this profile must not force them built-in.
  for key in CONFIG_SCHED_WALT CONFIG_CPU_IDLE_GOV_QCOM_LPM \
    CONFIG_QCOM_BWMON CONFIG_QCOM_MEMLAT CONFIG_QTI_DEVFREQ_CDEV CONFIG_QTI_HW_MEMLAT_SCMI_CLIENT \
    CONFIG_QTI_SCMI_MEMLAT_PROTOCOL CONFIG_INTERCONNECT_QCOM \
    CONFIG_INTERCONNECT_QCOM_KALAMA CONFIG_INTERCONNECT_QCOM_RPMH \
    CONFIG_SM_GPUCC_KALAMA CONFIG_ZRAM CONFIG_ZSMALLOC; do
    grep -qE "^${key}=(y|m)$" "$config_file" || {
      echo "::error::Required OnePlus power-management support is missing: $key"
      return 1
    }
  done
  # ZRAM remains in the ROM-managed module layout. Require at least one
  # compressor backend, but do not force a compressor or alter runtime sizing.
  if ! grep -qE '^CONFIG_CRYPTO_(LZ4|LZ4HC|LZO|ZSTD|842)=(y|m)    echo "::error::Qualcomm anonymous/file reclaim balancing is not enabled."
    return 1
  }

  # These are intentionally built-in, not merely present as modules.
  # The explicit checks make dependency-driven Kconfig downgrades fatal.
  for key in CONFIG_INET CONFIG_IPV6 CONFIG_NETFILTER CONFIG_IP6_NF_IPTABLES \
    CONFIG_NF_CONNTRACK CONFIG_NETFILTER_ADVANCED CONFIG_NET_SCH_CAKE \
    CONFIG_NET_SCH_PIE CONFIG_IP6_NF_NAT CONFIG_IP6_NF_TARGET_MASQUERADE \
    CONFIG_NTSYNC CONFIG_ENERGY_MODEL CONFIG_UCLAMP_TASK \
    CONFIG_UCLAMP_TASK_GROUP CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL \
    CONFIG_CPU_FREQ_GOV_SCHEDUTIL CONFIG_CPU_IDLE CONFIG_CPU_IDLE_GOV_MENU \
    CONFIG_CPU_IDLE_GOV_TEO CONFIG_NO_HZ CONFIG_PSI; do
    grep -Fqx "${key}=y" "$config_file" || {
      echo "::error::Required built-in WildKernels feature did not survive olddefconfig: $key"
      return 1
    }
  done
}
 "$config_file"; then
    echo "::error::ZRAM is enabled but no supported compression backend is configured."
    return 1
  fi
  grep -Fqx 'CONFIG_QCOM_BALANCE_ANON_FILE_RECLAIM=y' "$config_file" || {
    echo "::error::Qualcomm anonymous/file reclaim balancing is not enabled."
    return 1
  }

  # These are intentionally built-in, not merely present as modules.
  # The explicit checks make dependency-driven Kconfig downgrades fatal.
  for key in CONFIG_INET CONFIG_IPV6 CONFIG_NETFILTER CONFIG_IP6_NF_IPTABLES \
    CONFIG_NF_CONNTRACK CONFIG_NETFILTER_ADVANCED CONFIG_NET_SCH_CAKE \
    CONFIG_NET_SCH_PIE CONFIG_IP6_NF_NAT CONFIG_IP6_NF_TARGET_MASQUERADE \
    CONFIG_NTSYNC CONFIG_ENERGY_MODEL CONFIG_UCLAMP_TASK \
    CONFIG_UCLAMP_TASK_GROUP CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL \
    CONFIG_CPU_FREQ_GOV_SCHEDUTIL CONFIG_CPU_IDLE CONFIG_CPU_IDLE_GOV_MENU \
    CONFIG_CPU_IDLE_GOV_TEO CONFIG_NO_HZ CONFIG_PSI; do
    grep -Fqx "${key}=y" "$config_file" || {
      echo "::error::Required built-in WildKernels feature did not survive olddefconfig: $key"
      return 1
    }
  done
}
