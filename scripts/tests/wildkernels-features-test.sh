#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

(
  cd "$TMP"
  mkdir -p security
  cat > security/Kconfig <<'EOF'
menu "Security options"
config SECURITY
  bool "Security"
endmenu
EOF
  : > security/Makefile
  # shellcheck source=../lib/wildkernels-features.sh
  . "$ROOT/scripts/lib/wildkernels-features.sh"

  register_wildkernels_bbg
  grep -Fqx 'source "security/baseband-guard/Kconfig"' security/Kconfig
  grep -Fqx 'obj-$(CONFIG_BBG) += baseband-guard/' security/Makefile
  python3 - <<'PY'
from pathlib import Path
s = Path("security/Kconfig").read_text()
assert s.count('source "security/baseband-guard/Kconfig"') == 1
assert s.index('source "security/baseband-guard/Kconfig"') < s.rindex("endmenu")
assert r"\n" not in s
PY

  register_wildkernels_bbg
  test "$(grep -Fc 'source "security/baseband-guard/Kconfig"' security/Kconfig)" -eq 1
  test "$(grep -Fc 'obj-$(CONFIG_BBG) += baseband-guard/' security/Makefile)" -eq 1
)


(
  cd "$TMP"
  . "$ROOT/scripts/lib/wildkernels-features.sh"
  export PROFILE_ID=sm8550-oneplus-open-crdroid
  export GITHUB_STEP_SUMMARY="$TMP/power-summary.md"
  config="$TMP/wildkernels.config"
  read -r -a keys <<< "CONFIG_INET CONFIG_IPV6 CONFIG_NETFILTER CONFIG_TCP_CONG_ADVANCED CONFIG_TCP_CONG_BBR CONFIG_TCP_CONG_BBR3 CONFIG_NET_SCH_CAKE CONFIG_NET_SCH_PIE CONFIG_IP_SET CONFIG_IP6_NF_IPTABLES CONFIG_NF_CONNTRACK CONFIG_NETFILTER_ADVANCED CONFIG_IP6_NF_NAT CONFIG_NETFILTER_XT_TARGET_HL CONFIG_NTSYNC CONFIG_BBG CONFIG_OPLUS_SDP_900MA CONFIG_LTO_CLANG_THIN CONFIG_LTO_CLANG CONFIG_NAMESPACES CONFIG_SYSVIPC CONFIG_POSIX_MQUEUE CONFIG_IPC_NS CONFIG_PID_NS CONFIG_DEVTMPFS CONFIG_NETFILTER_XT_MATCH_ADDRTYPE CONFIG_USER_NS CONFIG_IP6_NF_TARGET_MASQUERADE CONFIG_MACVLAN CONFIG_IP_SET_HASH_IP CONFIG_IP_SET_HASH_NET CONFIG_NETFILTER_XT_SET CONFIG_TMPFS_POSIX_ACL CONFIG_ENERGY_MODEL CONFIG_UCLAMP_TASK CONFIG_UCLAMP_TASK_GROUP CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL CONFIG_CPU_FREQ_GOV_SCHEDUTIL CONFIG_CPU_IDLE CONFIG_CPU_IDLE_GOV_MENU CONFIG_CPU_IDLE_GOV_TEO CONFIG_NO_HZ CONFIG_PSI"
  : > "$config"
  for key in "${keys[@]}"; do
    printf '# %s is not set\n' "$key" >> "$config"
  done
  printf 'CONFIG_LSM="selinux,bpf"\n' >> "$config"
  printf '%s\n' \
    'CONFIG_SCHED_WALT=m' \
    'CONFIG_CPU_IDLE_GOV_QCOM_LPM=m' \
    'CONFIG_QCOM_BWMON=m' \
    'CONFIG_QCOM_MEMLAT=m' \
    'CONFIG_QTI_DEVFREQ_CDEV=m' \
    'CONFIG_QTI_HW_MEMLAT_SCMI_CLIENT=m' \
    'CONFIG_QTI_SCMI_MEMLAT_PROTOCOL=m' \
    'CONFIG_INTERCONNECT_QCOM=m' \
    'CONFIG_INTERCONNECT_QCOM_KALAMA=m' \
    'CONFIG_INTERCONNECT_QCOM_RPMH=m' \
    'CONFIG_SM_GPUCC_KALAMA=m' \
    'CONFIG_ZRAM=m' \
    'CONFIG_ZSMALLOC=m' \
    'CONFIG_CRYPTO_LZ4=m' \
    'CONFIG_QCOM_BALANCE_ANON_FILE_RECLAIM=y' \
    >> "$config"
  apply_wildkernels_prerequisite_config "$config"
  apply_wildkernels_config "$config"
  verify_wildkernels_config "$config"
  apply_wildkernels_config "$config"
  test "$(grep -o 'baseband_guard' "$config" | wc -l)" -eq 1
  for key in CONFIG_NET_SCH_CAKE CONFIG_NET_SCH_PIE CONFIG_IP6_NF_NAT CONFIG_IP6_NF_TARGET_MASQUERADE CONFIG_NTSYNC; do
    grep -Fqx "${key}=y" "$config"
  done
  for key in CONFIG_INET CONFIG_IPV6 CONFIG_NETFILTER CONFIG_IP6_NF_IPTABLES CONFIG_NF_CONNTRACK CONFIG_NETFILTER_ADVANCED; do
    grep -Fqx "${key}=y" "$config"
  done
  for key in CONFIG_ENERGY_MODEL CONFIG_UCLAMP_TASK CONFIG_UCLAMP_TASK_GROUP \
    CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL CONFIG_CPU_FREQ_GOV_SCHEDUTIL \
    CONFIG_CPU_IDLE CONFIG_CPU_IDLE_GOV_MENU CONFIG_CPU_IDLE_GOV_TEO CONFIG_NO_HZ CONFIG_PSI; do
    grep -Fqx "${key}=y" "$config"
  done

  # Exercise the EAS/EM source guard with the target's expected registration
  # and scheduler hooks, without requiring a complete kernel source checkout.
  mkdir -p drivers/cpufreq drivers/opp kernel/sched
  printf '%s\n' '.register_em = cpufreq_register_em_with_opp,' > drivers/cpufreq/qcom-cpufreq-hw.c
  printf '%s\n' 'em_dev_register_perf_domain' > drivers/opp/of.c
  printf '%s\n' 'em_cpu_get' > kernel/sched/topology.c
  printf '%s\n' 'find_energy_efficient_cpu' > kernel/sched/fair.c
  verify_wildkernels_power_source
)

echo "PASS: BBG registration and WildKernels config are valid and idempotent"
