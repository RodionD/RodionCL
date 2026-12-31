#!/bin/bash
set -euo pipefail

##
# Set variables
##
CALC_URL="${CALC_URL:-https://ftp.acc.umu.se/mirror/calculate-linux.org/release/}"
CALC_URL="${CALC_URL%/}/"
GIT_URL="${GIT_URL:-https://github.com/RodionD/RodionCL}"
IMAGE_DIR="${IMAGE_DIR:-/var/calculate/linux}"
COMPRESS="${COMPRESS:-zstd}"
IF_BREAK=0
BUILD_IMAGE=1
PRETEND_ONLY=0
PROFILE_ARG=""

if [[ ${EUID} -eq 0 ]]; then
	SUDO=""
else
	SUDO="sudo"
fi

##
# Color Variables
##
green='\e[32m'
blue='\e[34m'
red='\e[31m'
clear='\e[0m'

##
# Color Functions
##
ColorGreen(){
	echo -ne "${green}$1${clear}"
}
ColorBlue(){
	echo -ne "${blue}$1${clear}"
}
ColorRed(){
	echo -ne "${red}$1${clear}"
}

usage() {
	cat <<EOF
Usage: $0 [cldo|cldlwc|cldlite] [options]

Options:
  --break       Break existing build and recreate from scratch
  --no-image    Skip cl-builder-image step
  --pretend     Run cl-builder-update with --pretend (implies --no-image)
  -h, --help    Show this help

Environment variables:
  CALC_URL      Release mirror URL (default: ${CALC_URL})
  GIT_URL       Overlay Git URL (default: ${GIT_URL})
  IMAGE_DIR     Output ISO directory (default: ${IMAGE_DIR})
  COMPRESS      Squashfs compressor (default: ${COMPRESS})
EOF
}

##
# Parse CLI arguments
##
while [[ $# -gt 0 ]]; do
	case "$1" in
		cldo|CLDO)       PROFILE_ARG="cldo" ;;
		cldlwc|CLDLWC)   PROFILE_ARG="cldlwc" ;;
		cldlite|CLDLite) PROFILE_ARG="cldlite" ;;
		--break)         IF_BREAK=1 ;;
		--no-image)      BUILD_IMAGE=0 ;;
		--pretend)       PRETEND_ONLY=1; BUILD_IMAGE=0 ;;
		-h|--help)       usage; exit 0 ;;
		*)
			echo -e "${red}Unknown argument: $1${clear}" >&2
			usage >&2
			exit 1
			;;
	esac
	shift
done

##
# Set distribution variables
##
set_cldo() {
	CALC_DIST="cls"
	BUILD_ID="cldo"
	PROFILE_NAME="CLDO"
}

set_cldlwc() {
	CALC_DIST="cls"
	BUILD_ID="cldlwc"
	PROFILE_NAME="CLDLWC"
}

set_cldlite() {
	CALC_DIST="cld"
	BUILD_ID="cldlite"
	PROFILE_NAME="CLDLite"
}

##
# Show main_menu
##
main_menu(){
	echo -ne "
	Select distribution
	$(ColorGreen '1)') CLDO (OpenBox / X11)
	$(ColorGreen '2)') CLDLWC (Labwc / Wayland)
	$(ColorGreen '3)') CLDLite (Plasma 6)
	$(ColorRed   '0)') Skip script
	$(ColorBlue 'Choose an option:') "

	read -r a
	case $a in
		1) set_cldo ;;
		2) set_cldlwc ;;
		3) set_cldlite ;;
		0) exit 0 ;;
		*) echo -e "${red}Wrong option.${clear}" ; main_menu ;;
	esac
}

##
# Show break_menu
##
break_menu(){
	echo "break_menu"
	echo -ne "
	$(ColorGreen 'u)') Update current build
	$(ColorRed   'b)') Break current build and recreate build
	$(ColorBlue 'Choose an option:') "

	read -r a
	case $a in
		u) IF_BREAK=0 ;;
		b) IF_BREAK=1 ;;
		*) echo -e "${red}Wrong option.${clear}" ; break_menu ;;
	esac
}

##
# Check required tools
##
for cmd in curl cl-builder-prepare cl-builder-update cl-builder-profile cl-builder-image cl-builder-break; do
	if ! command -v "${cmd}" >/dev/null 2>&1; then
		echo -e "$(ColorRed "Required command not found: ${cmd}")" >&2
		exit 1
	fi
done

##
# Select profile
##
case "${PROFILE_ARG}" in
	cldo)    set_cldo ;;
	cldlwc)  set_cldlwc ;;
	cldlite) set_cldlite ;;
	"")      main_menu ;;
esac

## Find last available release date (works with both absolute and relative mirror hrefs)
LAST_DATE=$(curl -fsSL "${CALC_URL}" \
	| grep -oE 'href="([^"]*/)?[0-9]{8}/"' \
	| grep -oE '[0-9]{8}/' \
	| sort -V \
	| tail -n 1 || true)
if [[ -z "${LAST_DATE}" ]]; then
	echo -e "$(ColorRed "Failed to fetch release list from ${CALC_URL}")" >&2
	exit 1
fi
echo -e "$(ColorGreen "LAST DATE: ${LAST_DATE}")"

## Last release URL
LAST_RELEASE="${CALC_URL}${LAST_DATE}"
echo -e "$(ColorGreen "LAST RELEASE: ${LAST_RELEASE}")"

## Last release ISO name
ISO_NAME=$(curl -fsSL "${LAST_RELEASE}" \
	| grep -oE "href=\"([^\"]*/)?${CALC_DIST}-[^\"/]+\.iso\"" \
	| grep -oE "${CALC_DIST}-[^\"/]+\.iso" \
	| sort -V \
	| tail -n 1 || true)
if [[ -z "${ISO_NAME}" ]]; then
	echo -e "$(ColorRed "Failed to find ${CALC_DIST}-*.iso at ${LAST_RELEASE}")" >&2
	exit 1
fi
echo -e "$(ColorGreen "ISO NAME: ${ISO_NAME}")"

## Download last release ISO if not exist (with resume & SHA256 verification)
download_iso() {
	if [[ ! -f "./${ISO_NAME}" ]]; then
		echo -e "$(ColorGreen 'Download fresh ISO')"
		echo "curl -fSL -C - --retry 5 --retry-delay 3 ${LAST_RELEASE}${ISO_NAME} -o ${ISO_NAME}.part"
		curl -fSL -C - --retry 5 --retry-delay 3 "${LAST_RELEASE}${ISO_NAME}" -o "${ISO_NAME}.part"
		mv -f "${ISO_NAME}.part" "${ISO_NAME}"
		echo -e "$(ColorGreen 'ISO is downloaded')"
	else
		echo -e "$(ColorGreen 'ISO already exists locally')"
	fi

	if command -v sha256sum >/dev/null 2>&1; then
		local expected_sum
		expected_sum=$(curl -fsSL "${LAST_RELEASE}SHA256SUMS" 2>/dev/null \
			| grep -E "[[:space:]]\*?${ISO_NAME}$" \
			| awk '{print $1}' \
			| head -n 1 || true)
		if [[ -n "${expected_sum}" ]]; then
			echo -e "$(ColorGreen "Verifying SHA256 for ${ISO_NAME}...")"
			if ! echo "${expected_sum}  ${ISO_NAME}" | sha256sum -c -; then
				echo -e "$(ColorRed "Checksum mismatch! Removing corrupted ${ISO_NAME} — re-run to download cleanly.")" >&2
				rm -f "${ISO_NAME}"
				exit 1
			fi
		fi
	fi
}

## Prepare new build steps
prepare_steps() {
	## Prepare new build
	echo -e "$(ColorGreen 'Prepare new build')"
	echo "cl-builder-prepare --id ${BUILD_ID} --iso ${ISO_NAME} -f"
	${SUDO} cl-builder-prepare --id "${BUILD_ID}" --iso "${ISO_NAME}" -f

	## First build update without updating packages, only portage tree and overlays
	echo -e "$(ColorGreen 'First build update without updating packages, only portage tree and overlays')"
	echo "cl-builder-update --id ${BUILD_ID} --scan ON -s -e -f"
	${SUDO} cl-builder-update --id "${BUILD_ID}" --scan ON -s -e -f

	## Change profile to necessary
	echo -e "$(ColorGreen 'Change profile to necessary')"
	echo "cl-builder-profile --id ${BUILD_ID} -u -f --url ${GIT_URL} ${PROFILE_NAME}"
	${SUDO} cl-builder-profile --id "${BUILD_ID}" -u -f --url "${GIT_URL}" "${PROFILE_NAME}"
}

## Update current build and build iso steps
update_steps() {
	## Second build update with new profile
	local update_flags=(--id "${BUILD_ID}" --scan ON -e -f)
	if [[ ${PRETEND_ONLY} -eq 1 ]]; then
		update_flags+=(--pretend ON)
	fi

	echo -e "$(ColorGreen 'Second build update with new profile')"
	echo "cl-builder-update ${update_flags[*]}"
	${SUDO} cl-builder-update "${update_flags[@]}"

	if [[ ${BUILD_IMAGE} -eq 1 ]]; then
		## Build image
		local release_tag="${LAST_DATE%/}"
		local out_iso="${IMAGE_DIR}/${BUILD_ID}-${release_tag}-x86_64.iso"
		echo -e "$(ColorGreen 'Build image')"
		echo "cl-builder-image --id ${BUILD_ID} -f -V OFF --keep-tree OFF -c ${COMPRESS} --image ${out_iso}"
		${SUDO} cl-builder-image --id "${BUILD_ID}" -f -V OFF --keep-tree OFF -c "${COMPRESS}" --image "${out_iso}"
	else
		echo -e "$(ColorBlue 'Skipping cl-builder-image step')"
	fi
}

break_step() {
	## Break current build
	echo -e "$(ColorGreen 'Break current build')"
	echo "cl-builder-break --id ${BUILD_ID} --clear ON --clear-pkg ON -f || true"
	${SUDO} cl-builder-break --id "${BUILD_ID}" --clear ON --clear-pkg ON -f || true
}

## Read active cl build id (strip ANSI color sequences)
echo "cl-builder-update --id list"
BUILD_LINE=$(${SUDO} cl-builder-update --id list 2>/dev/null \
	| sed -r 's/\x1b\[[0-9;]*[a-zA-Z]//g' \
	| tail -n +2 \
	| grep -w "${BUILD_ID}" \
	| head -n 1 \
	| xargs echo -n || true)

read -ra strarr <<< "${BUILD_LINE}"

if [[ ${#strarr[@]} -gt 0 ]]; then
	echo "Build with this ID exists: ${BUILD_LINE}"

	if [[ "${strarr[-1]:0:1}" == '(' ]]; then
		echo -e "$(ColorRed 'Current build is broken/illegal')"
		break_step
		download_iso
		prepare_steps
	else
		if [[ ${IF_BREAK} -eq 0 && -z "${PROFILE_ARG}" ]]; then
			break_menu
		fi
		if [[ ${IF_BREAK} -eq 1 ]]; then
			break_step
			download_iso
			prepare_steps
		fi
	fi

	update_steps
else
	echo "Build with this ID does not exist"
	download_iso
	prepare_steps
	update_steps
fi

exit 0
