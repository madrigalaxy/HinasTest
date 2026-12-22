#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CONFIG_FRAGMENT="${REPO_ROOT}/config/hinas-abi.fragment"
EXPECTED_KVER="4.4.35_ecoo_81082668"
HOSTCFLAGS_VAL="-fcommon"

prepare_kernel() {
  local KDIR="$1"
  echo "=== Preparing kernel in ${KDIR} ==="
  cd "${KDIR}"

  # Prevent '+' suffix in utsrelease from git dirty state
  : > .scmversion

  # Start from HiSTB hi3798mv100 default config
  cp arch/arm/configs/hi3798mv100_defconfig .config

  # Apply ABI flags empirically collected from running HiNAS 4.4.35_ecoo_81082668
  # and its working rtl8188eu.ko module.
  while IFS= read -r raw_line || [[ -n "${raw_line}" ]]; do
    line="${raw_line%%#*}"
    line="$(echo "${line}" | xargs)"
    [[ -z "${line}" ]] && continue
    if [[ "${line}" =~ ^([A-Z0-9_]+)=n$ ]]; then
      ./scripts/config --disable "${BASH_REMATCH[1]}"
    elif [[ "${line}" =~ ^([A-Z0-9_]+)=y$ ]]; then
      ./scripts/config --enable "${BASH_REMATCH[1]}"
    elif [[ "${line}" =~ ^([A-Z0-9_]+)=m$ ]]; then
      ./scripts/config --module "${BASH_REMATCH[1]}"
    elif [[ "${line}" =~ ^([A-Z0-9_]+)=\"(.*)\"$ ]]; then
      ./scripts/config --set-str "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    elif [[ "${line}" =~ ^([A-Z0-9_]+)=(.+)$ ]]; then
      ./scripts/config --set-val "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    fi
  done < "${CONFIG_FRAGMENT}"

  make ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- HOSTCFLAGS="${HOSTCFLAGS_VAL}" olddefconfig

  # Double-check critical ABI options after olddefconfig
  echo "=== Critical .config values ==="
  grep -E '^(CONFIG_LOCALVERSION|CONFIG_LOCALVERSION_AUTO|CONFIG_VMSPLIT_|CONFIG_PAGE_OFFSET|CONFIG_SMP|CONFIG_PREEMPT|CONFIG_MODVERSIONS|CONFIG_MODULE_UNLOAD|CONFIG_ARM_PATCH_PHYS_VIRT|CONFIG_THUMB2_KERNEL|CONFIG_CC_STACKPROTECTOR|CONFIG_FUNCTION_TRACER|CONFIG_FTRACE|CONFIG_DYNAMIC_DEBUG|CONFIG_DEBUG_LOCK_ALLOC|CONFIG_DEBUG_MUTEXES|CONFIG_DEBUG_SPINLOCK|CONFIG_LOCKDEP|CONFIG_KASAN|CONFIG_SLUB|CONFIG_PCI|CONFIG_PCI_MSI|CONFIG_PCI_MSI_IRQ_DOMAIN|CONFIG_GENERIC_MSI_IRQ|CONFIG_GENERIC_MSI_IRQ_DOMAIN|CONFIG_CGROUPS|CONFIG_MEMCG|CONFIG_CGROUP_NET_PRIO|CONFIG_CGROUP_NET_CLASSID|CONFIG_NET_NS|CONFIG_NETCONSOLE|CONFIG_NETPOLL|CONFIG_NET_POLL_CONTROLLER|CONFIG_NET_RX_BUSY_POLL|CONFIG_RFS_ACCEL|CONFIG_NETFILTER|CONFIG_BRIDGE_NETFILTER|CONFIG_NF_CONNTRACK|CONFIG_NETWORK_SECMARK|CONFIG_CFG80211|CONFIG_MAC80211|CONFIG_RFKILL|CONFIG_WIRELESS_EXT|CONFIG_WEXT_PRIV|CONFIG_PAGE_EXTENSION|CONFIG_HIGHMEM|CONFIG_PM_SLEEP|CONFIG_WAKELOCK|CONFIG_SECURITY|CONFIG_AUDIT)=' .config || true

  # Prepare scripts, generated headers (including utsrelease.h, bounds.h, asm-offsets.h)
  make ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- HOSTCFLAGS="${HOSTCFLAGS_VAL}" modules_prepare -j"$(nproc)"

  # Guarantee exact utsrelease / kernel.release
  printf '%s\n' "${EXPECTED_KVER}" > include/config/kernel.release
  sed -i "s/^#define UTS_RELEASE .*/#define UTS_RELEASE \"${EXPECTED_KVER}\"/" include/generated/utsrelease.h
  echo "=== Generated utsrelease.h ==="
  cat include/generated/utsrelease.h
}

build_driver() {
  local KDIR="$1"
  local DDIR="$2"
  local OUTDIR="$3"

  echo "=== Building RTL8192EU driver in ${DDIR} ==="
  mkdir -p "${OUTDIR}"
  cd "${DDIR}"

  # Linux 4.4 scripts/Makefile.lib defines ccflags-y += $(EXTRA_CFLAGS) and
  # ldflags-y += $(EXTRA_LDFLAGS), which mutually recurse with the pre-2.6.24
  # compatibility lines at the end of Mange's Makefile during MODPOST.
  sed -i '/^EXTRA_CFLAGS += \$(ccflags-y)$/d; /^EXTRA_LDFLAGS += \$(ldflags-y)$/d' Makefile

  # Build against prepared kernel tree without needing full vmlinux Module.symvers
  # (Target kernel has CONFIG_MODVERSIONS=n; undefined symbols are validated post-build.)
  make \
    CONFIG_PLATFORM_I386_PC=n \
    CONFIG_PLATFORM_ARM_RPI=y \
    CONFIG_POWER_SAVING=n \
    CONFIG_USB_AUTOSUSPEND=n \
    CONFIG_RTW_DEBUG=n \
    ARCH=arm \
    CROSS_COMPILE=arm-linux-gnueabihf- \
    KVER="${EXPECTED_KVER}" \
    KSRC="${KDIR}" \
    KBUILD_MODPOST_WARN=1 \
    USER_EXTRA_CFLAGS="-Wno-error" \
    modules -j"$(nproc)"

  if [[ ! -f 8192eu.ko ]]; then
    echo "ERROR: 8192eu.ko was not produced!" >&2
    exit 1
  fi

  cp 8192eu.ko "${OUTDIR}/8192eu.ko"
  cp "${KDIR}/.config" "${OUTDIR}/kernel.config"
  modinfo "${OUTDIR}/8192eu.ko" > "${OUTDIR}/modinfo.txt"
  arm-linux-gnueabihf-nm -u "${OUTDIR}/8192eu.ko" | awk '{print $2}' | sort -u > "${OUTDIR}/undefined_symbols.txt"
  arm-linux-gnueabihf-readelf -S "${OUTDIR}/8192eu.ko" > "${OUTDIR}/sections.txt"
  arm-linux-gnueabihf-readelf -p .comment "${OUTDIR}/8192eu.ko" > "${OUTDIR}/comment.txt" || true
  echo "=== Verifying wiphy->vendor_commands offset (target: 0x264) ==="
  arm-linux-gnueabihf-objdump -d "${OUTDIR}/8192eu.ko" | awk '/<rtw_cfgvendor_detach>:/,/^$/' | tee "${OUTDIR}/wiphy_offset_check.txt"
  if ! grep -q '#612' "${OUTDIR}/wiphy_offset_check.txt" && ! grep -qi '0x264' "${OUTDIR}/wiphy_offset_check.txt"; then
    echo "::warning::rtw_cfgvendor_detach does not show offset #612 (0x264) - check struct wiphy layout!"
  fi
  echo "=== Verifying rtw_netdev_ops size (target: 0x000000f8 = 248 bytes) ==="
  arm-linux-gnueabihf-readelf -sW "${OUTDIR}/8192eu.ko" | grep ' rtw_netdev_ops$' | tee "${OUTDIR}/netdev_ops_size.txt"
  echo "=== Build complete: $(wc -l < "${OUTDIR}/undefined_symbols.txt") undefined symbols ==="
}

case "${1:-}" in
  prepare)
    prepare_kernel "$2"
    ;;
  build)
    build_driver "$2" "$3" "$4"
    ;;
  *)
    echo "Usage: $0 {prepare <kernel_dir> | build <kernel_dir> <driver_dir> <out_dir>}" >&2
    exit 2
    ;;
esac
