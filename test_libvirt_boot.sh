#!/bin/bash
set -euo pipefail

##
# Boot a Calculate Linux cl-builder rootfs directly in libvirt via virtiofs
# (no ISO / squashfs build required).
#
# Uses Calculate's built-in dracut virtiofs module (root=virtiofs:rootfs)
# with a temporary overlayfs so the builder directory stays untouched.
##

BUILD_ID="cldlite"
ROOTFS_DIR=""
VM_NAME=""
RAM_MB=4096
VCPUS=4
DIRECT_MODE=0
AUTOLOGIN=1
CLEANUP_ONLY=0
DRY_RUN=0
LIBVIRT_URI="${LIBVIRT_URI:-qemu:///system}"

if [[ ${EUID} -eq 0 ]]; then
	SUDO=""
else
	SUDO="sudo"
fi

usage() {
	cat <<EOF
Usage: $0 [build_id] [options]

Arguments:
  build_id          cl-builder ID (default: cldlite)

Options:
  --rootfs DIR      Explicit rootfs directory (skips cl-builder auto-detection)
  --name NAME       libvirt VM name (default: cl-test-<build_id>)
  --ram MB          Memory in MiB (default: ${RAM_MB})
  --vcpus N         vCPU count (default: ${VCPUS})
  --no-autologin    Disable LiveCD guest autologin (to test greeter/login screen)
  --direct          Pass rootfs directly without overlayfs (writes go to rootfs!)
  --cleanup         Stop VM and unmount temporary overlayfs
  --dry-run         Generate and print libvirt XML without starting VM
  -h, --help        Show this help

Environment variables:
  LIBVIRT_URI       libvirt URI (default: ${LIBVIRT_URI})
EOF
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--rootfs)       ROOTFS_DIR="$2"; shift 2 ;;
		--name)         VM_NAME="$2"; shift 2 ;;
		--ram)          RAM_MB="$2"; shift 2 ;;
		--vcpus)        VCPUS="$2"; shift 2 ;;
		--no-autologin) AUTOLOGIN=0; shift ;;
		--direct)       DIRECT_MODE=1; shift ;;
		--cleanup)      CLEANUP_ONLY=1; shift ;;
		--dry-run)      DRY_RUN=1; shift ;;
		-h|--help)      usage; exit 0 ;;
		-*)
			echo "Unknown option: $1" >&2
			usage >&2
			exit 1
			;;
		*)
			BUILD_ID="$1"
			shift
			;;
	esac
done

VM_NAME="${VM_NAME:-cl-test-${BUILD_ID}}"
WORK_BASE="/tmp/cl-libvirt-${BUILD_ID}"
MERGED_DIR="${WORK_BASE}/merged"
XML_FILE="${WORK_BASE}/${VM_NAME}.xml"

cleanup() {
	if command -v virsh >/dev/null 2>&1; then
		if ${SUDO} virsh -c "${LIBVIRT_URI}" dominfo "${VM_NAME}" >/dev/null 2>&1; then
			echo "Stopping VM ${VM_NAME}..."
			${SUDO} virsh -c "${LIBVIRT_URI}" destroy "${VM_NAME}" >/dev/null 2>&1 || true
		fi
	fi
	if mountpoint -q "${MERGED_DIR}" 2>/dev/null; then
		echo "Unmounting ${MERGED_DIR}..."
		${SUDO} umount "${MERGED_DIR}"
	fi
	if [[ -d "${WORK_BASE}" ]]; then
		echo "Cleaning ${WORK_BASE}..."
		${SUDO} rm -rf "${WORK_BASE}"
	fi
	echo "Cleanup complete."
}

if [[ ${CLEANUP_ONLY} -eq 1 ]]; then
	cleanup
	exit 0
fi

detect_rootfs() {
	if [[ -n "${ROOTFS_DIR}" ]]; then
		echo "${ROOTFS_DIR}"
		return
	fi

	# 1. Read exact mount directory from Calculate builder storage (builder.env)
	local builder_env="/var/lib/calculate/calculate-builder/builder.env"
	if ${SUDO} test -r "${builder_env}" && command -v python3 >/dev/null 2>&1; then
		local from_env
		from_env=$(${SUDO} python3 - "${builder_env}" "${BUILD_ID}" <<'PY' 2>/dev/null || true
import configparser, sys
cfg = configparser.ConfigParser()
cfg.read(sys.argv[1])
bid = sys.argv[2]
if bid in cfg and "directory" in cfg[bid]:
    print(cfg[bid]["directory"].strip())
PY
)
		if [[ -n "${from_env}" ]] && ${SUDO} test -d "${from_env}/boot"; then
			echo "${from_env}"
			return
		fi
	fi

	# 2. Fallback to standard Calculate builder mount and prepare paths
	for candidate in \
		"/run/calculate/mount/${BUILD_ID}" \
		"/run/calculate/mount/builder-${BUILD_ID}" \
		"/var/calculate/builder/${BUILD_ID}" \
		"/var/calculate/builder"; do
		if ${SUDO} test -d "${candidate}/boot" && ${SUDO} test -d "${candidate}/etc"; then
			echo "${candidate}"
			return
		fi
	done

	echo ""
}

ROOTFS_DIR=$(detect_rootfs)
if [[ -z "${ROOTFS_DIR}" ]] || ! ${SUDO} test -d "${ROOTFS_DIR}/boot"; then
	echo "Error: Could not find rootfs with /boot for build ID '${BUILD_ID}'." >&2
	echo "Run './cld_custom_build.sh ${BUILD_ID} --no-image' first, or pass --rootfs DIR." >&2
	exit 1
fi

KERNEL_SRC=$(${SUDO} find "${ROOTFS_DIR}/boot" -maxdepth 1 -type f -name 'vmlinuz-*' 2>/dev/null | sort -V | tail -n 1 || true)
INITRD_SRC=$(${SUDO} find "${ROOTFS_DIR}/boot" -maxdepth 1 -type f -name 'initramfs-*.img' 2>/dev/null | sort -V | tail -n 1 || true)

if [[ -z "${KERNEL_SRC}" || -z "${INITRD_SRC}" ]]; then
	echo "Error: Kernel or initramfs not found in ${ROOTFS_DIR}/boot" >&2
	exit 1
fi

echo "Using rootfs:  ${ROOTFS_DIR}"
echo "Using kernel:  ${KERNEL_SRC}"
echo "Using initrd:  ${INITRD_SRC}"

mkdir -p "${WORK_BASE}"
SHARE_DIR="${ROOTFS_DIR}"

if [[ ${DRY_RUN} -eq 0 ]]; then
	if ! command -v virsh >/dev/null 2>&1; then
		echo "Error: virsh not found. Install libvirt on the host machine." >&2
		exit 1
	fi

	# Copy kernel & initrd to /tmp so qemu user can always read them
	${SUDO} cp -f "${KERNEL_SRC}" "${WORK_BASE}/vmlinuz"
	${SUDO} cp -f "${INITRD_SRC}" "${WORK_BASE}/initramfs.img"
	${SUDO} chmod 0644 "${WORK_BASE}/vmlinuz" "${WORK_BASE}/initramfs.img"
	${SUDO} chmod 0755 "${WORK_BASE}"

	if [[ ${DIRECT_MODE} -eq 0 ]]; then
		if mountpoint -q "${MERGED_DIR}" 2>/dev/null; then
			${SUDO} umount "${MERGED_DIR}"
		fi
		${SUDO} rm -rf "${WORK_BASE}/upper" "${WORK_BASE}/work" "${MERGED_DIR}"
		${SUDO} mkdir -p "${WORK_BASE}/upper" "${WORK_BASE}/work" "${MERGED_DIR}"
		# Keep /proc, /sys, /dev empty in upper layer so host bind-mounts are masked
		${SUDO} mount -t overlay overlay \
			-o "lowerdir=${ROOTFS_DIR},upperdir=${WORK_BASE}/upper,workdir=${WORK_BASE}/work" \
			"${MERGED_DIR}"

		# Emulate LiveCD first-boot Calculate setup inside the throwaway overlay
		# (configures DISPLAYMANAGER, creates guest user, applies 3_ac_install_live)
		if ${SUDO} test -x "${MERGED_DIR}/etc/init.d/calculate"; then
			${SUDO} mkdir -p "${MERGED_DIR}/etc/runlevels/boot"
			${SUDO} ln -sfn /etc/init.d/calculate "${MERGED_DIR}/etc/runlevels/boot/calculate"
		fi
		# Pre-enable NetworkManager in default runlevel BEFORE OpenRC boots (on virtiofs
		# root, os_root_type != livecd so /etc/init.d/calculate skips --network on).
		if ${SUDO} test -x "${MERGED_DIR}/etc/init.d/NetworkManager"; then
			${SUDO} mkdir -p "${MERGED_DIR}/etc/runlevels/default"
			${SUDO} ln -sfn /etc/init.d/NetworkManager "${MERGED_DIR}/etc/runlevels/default/NetworkManager"
		fi
		# Emulate LiveCD guest autologin right after /etc/init.d/calculate:
		${SUDO} sh -c "printf '#!/sbin/openrc-run\nAUTOLOGIN=%s\n' '${AUTOLOGIN}' > '${MERGED_DIR}/etc/init.d/cl-libvirt-live-init'"
		${SUDO} tee -a "${MERGED_DIR}/etc/init.d/cl-libvirt-live-init" >/dev/null <<'HOOK_EOF'
depend() {
	need localmount
	after calculate
	before display-manager
}
start() {
	if [ -x /etc/init.d/NetworkManager ] && [ ! -e /etc/runlevels/default/NetworkManager ]; then
		ln -sfn /etc/init.d/NetworkManager /etc/runlevels/default/NetworkManager
	fi
	if [ "${AUTOLOGIN}" = "1" ]; then
		if [ -f /etc/lightdm/lightdm.conf ]; then
			sed -i 's/^autologin-user=.*/autologin-user=guest/' /etc/lightdm/lightdm.conf
		fi
		if [ -f /etc/greetd/config.toml ] && ! grep -q '^\[initial_session\]' /etc/greetd/config.toml; then
			local cmd=""
			if [ -x /usr/bin/labwc ]; then
				cmd="/usr/libexec/calculate/greetd-session wayland /usr/bin/labwc"
			elif [ -x /usr/bin/openbox-session ]; then
				cmd="/usr/libexec/calculate/greetd-session x11 /usr/bin/openbox-session"
			fi
			if [ -n "$cmd" ]; then
				awk -v cmd="$cmd" '
					/^\[default_session\]/ {
						print "[initial_session]"
						print "command = \"" cmd "\""
						print "user = \"guest\""
						print ""
					}
					{ print }
				' /etc/greetd/config.toml > /etc/greetd/config.toml.tmp && \
					mv /etc/greetd/config.toml.tmp /etc/greetd/config.toml
			fi
		fi
	fi
	rc-update del cl-libvirt-live-init boot >/dev/null 2>&1 || true
	return 0
}
HOOK_EOF
		${SUDO} chmod 0755 "${MERGED_DIR}/etc/init.d/cl-libvirt-live-init"
		${SUDO} mkdir -p "${MERGED_DIR}/etc/runlevels/boot"
		${SUDO} ln -sfn /etc/init.d/cl-libvirt-live-init "${MERGED_DIR}/etc/runlevels/boot/cl-libvirt-live-init"
		SHARE_DIR="${MERGED_DIR}"
	fi
fi

KERNEL_PATH="${WORK_BASE}/vmlinuz"
INITRD_PATH="${WORK_BASE}/initramfs.img"

cat > "${XML_FILE}" <<EOF
<domain type='kvm'>
  <name>${VM_NAME}</name>
  <memory unit='MiB'>${RAM_MB}</memory>
  <vcpu placement='static'>${VCPUS}</vcpu>
  <memoryBacking>
    <source type='memfd'/>
    <access mode='shared'/>
  </memoryBacking>
  <os>
    <type arch='x86_64' machine='q35'>hvm</type>
    <kernel>${KERNEL_PATH}</kernel>
    <initrd>${INITRD_PATH}</initrd>
    <cmdline>root=virtiofs:rootfs rw console=tty0 console=ttyS0,115200</cmdline>
  </os>
  <features>
    <acpi/>
    <apic/>
  </features>
  <cpu mode='host-passthrough'/>
  <clock offset='utc'/>
  <on_poweroff>destroy</on_poweroff>
  <on_reboot>restart</on_reboot>
  <on_crash>destroy</on_crash>
  <devices>
    <filesystem type='mount' accessmode='passthrough'>
      <driver type='virtiofs'/>
      <source dir='${SHARE_DIR}'/>
      <target dir='rootfs'/>
    </filesystem>
    <interface type='network'>
      <source network='default'/>
      <model type='virtio'/>
    </interface>
    <serial type='pty'>
      <target port='0'/>
    </serial>
    <console type='pty'>
      <target type='serial' port='0'/>
    </console>
    <input type='tablet' bus='usb'/>
    <input type='keyboard' bus='virtio'/>
    <graphics type='spice' autoport='yes'>
      <listen type='address' address='127.0.0.1'/>
    </graphics>
    <video>
      <model type='virtio' heads='1'/>
    </video>
    <sound model='ich9'/>
  </devices>
</domain>
EOF

if [[ ${DRY_RUN} -eq 1 ]]; then
	echo "=== Generated libvirt XML (${XML_FILE}) ==="
	cat "${XML_FILE}"
	exit 0
fi

# Destroy previous transient instance with the same name if still running
if ${SUDO} virsh -c "${LIBVIRT_URI}" dominfo "${VM_NAME}" >/dev/null 2>&1; then
	${SUDO} virsh -c "${LIBVIRT_URI}" destroy "${VM_NAME}" >/dev/null 2>&1 || true
fi

echo "Starting transient libvirt VM '${VM_NAME}'..."
${SUDO} virsh -c "${LIBVIRT_URI}" create "${XML_FILE}"

echo ""
echo "VM '${VM_NAME}' is running (without ISO build)!"
echo "  Graphics (GUI):  virt-viewer --connect ${LIBVIRT_URI} ${VM_NAME}"
echo "  Serial console:  ${SUDO} virsh -c ${LIBVIRT_URI} console ${VM_NAME}"
echo "  Stop & cleanup:  $0 ${BUILD_ID} --cleanup"
