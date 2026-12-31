#!/bin/bash
set -euo pipefail

##
# Standalone ISO publisher for RodionCL (completely separate from cld_custom_build.sh).
#
# - Cloudflare R2: keeps ONLY the latest ISO (+ sidecar digests/lists, SHA256SUMS, index.html)
#   for each profile to stay comfortably within the 10 GB R2 free storage tier.
# - Synology NAS (optional): archives ISOs (+ sidecars) and retains the latest N copies
#   (default: 4) per profile, supporting both local SMB/NFS mounts and SSH rsync targets.
#
# Configuration is loaded from ~/.config/rodioncl-publish.env (if present) or env vars.
##

PUBLISH_CONFIG="${PUBLISH_CONFIG:-${HOME}/.config/rodioncl-publish.env}"
if [[ -f "${PUBLISH_CONFIG}" ]]; then
	# shellcheck source=/dev/null
	. "${PUBLISH_CONFIG}"
fi

IMAGE_DIR="${IMAGE_DIR:-/var/calculate/linux}"
PROFILES="${PROFILES:-cldlite cldo cldlwc}"

# Cloudflare R2 settings (via rclone remote)
R2_REMOTE="${R2_REMOTE:-r2}"
R2_BUCKET="${R2_BUCKET:-rodioncl}"
R2_PUBLIC_URL="${R2_PUBLIC_URL:-https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev}"
R2_PUBLIC_URL="${R2_PUBLIC_URL%/}"

# Synology NAS settings (local mount path OR user@host:/volume1/... SSH path; empty disables NAS sync)
NAS_DEST="${NAS_DEST:-}"
NAS_KEEP="${NAS_KEEP:-4}"
NAS_SSH_PORT="${NAS_SSH_PORT:-22}"

DO_R2=1
DO_NAS=1
DRY_RUN=0
MAKE_INDEX=1
MAKE_SHA256=1

usage() {
	cat <<EOF
Usage: $0 [options]

Options:
  --r2-only             Publish only to Cloudflare R2 (skip NAS)
  --nas-only            Archive only to Synology NAS (skip R2)
  --dir DIR             Directory containing built ISOs (default: ${IMAGE_DIR})
  --profiles "LIST"     Space-separated profile prefixes (default: "${PROFILES}")
  --keep N              Number of latest ISOs per profile to keep on NAS (default: ${NAS_KEEP})
  --no-index            Do not generate index.html for R2
  --no-sha256           Do not generate combined SHA256SUMS for R2
  --dry-run             Show what would be uploaded/deleted without making changes
  -h, --help            Show this help

Config file:
  ${PUBLISH_CONFIG} (override with PUBLISH_CONFIG=/path/to/file)

Environment / config variables:
  IMAGE_DIR             Source ISO directory (default: /var/calculate/linux)
  PROFILES              Profile prefixes (default: "cldlite cldo cldlwc")
  R2_REMOTE             rclone remote name (default: r2)
  R2_BUCKET             Cloudflare R2 bucket name (default: rodioncl)
  R2_PUBLIC_URL         Public R2 URL for index.html links
  NAS_DEST              NAS destination: /mnt/nas/RodionCL or user@nas:/volume1/iso/RodionCL
  NAS_KEEP              Copies per profile to keep on NAS (default: 4)
  NAS_SSH_PORT          SSH port when NAS_DEST uses user@host:/path (default: 22)
EOF
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--r2-only)    DO_R2=1; DO_NAS=0 ;;
		--nas-only)   DO_R2=0; DO_NAS=1 ;;
		--dir)        IMAGE_DIR="$2"; shift ;;
		--profiles)   PROFILES="$2"; shift ;;
		--keep)       NAS_KEEP="$2"; shift ;;
		--no-index)   MAKE_INDEX=0 ;;
		--no-sha256)  MAKE_SHA256=0 ;;
		--dry-run)    DRY_RUN=1 ;;
		-h|--help)    usage; exit 0 ;;
		*)
			echo "Unknown option: $1" >&2
			usage >&2
			exit 1
			;;
	esac
	shift
done

if [[ ! -d "${IMAGE_DIR}" ]]; then
	echo "Error: ISO directory not found: ${IMAGE_DIR}" >&2
	exit 1
fi

if ! [[ "${NAS_KEEP}" =~ ^[1-9][0-9]*$ ]]; then
	echo "Error: --keep / NAS_KEEP must be a positive integer (got '${NAS_KEEP}')" >&2
	exit 1
fi

# Find latest ISO for each configured profile
declare -A LATEST_ISO=()
FOUND_ANY=0

for prof in ${PROFILES}; do
	latest=$(find "${IMAGE_DIR}" -maxdepth 1 -type f -name "${prof}-*-x86_64.iso" 2>/dev/null \
		| sort -V \
		| tail -n 1 || true)
	if [[ -n "${latest}" ]]; then
		LATEST_ISO["${prof}"]="${latest}"
		FOUND_ANY=1
		echo "Latest [${prof}]: $(basename "${latest}")"
	else
		echo "Warning: no ${prof}-*-x86_64.iso found in ${IMAGE_DIR}" >&2
	fi
done

if [[ ${FOUND_ANY} -eq 0 ]]; then
	echo "Error: no matching ISO files found in ${IMAGE_DIR}" >&2
	exit 1
fi

# Collect an ISO and all its sidecar files (.iso.*, .list)
collect_sidecars() {
	local iso_path="$1"
	local base_no_ext="${iso_path%.iso}"
	printf '%s\n' "${iso_path}"
	shopt -s nullglob
	local f
	for f in "${iso_path}".* "${base_no_ext}.list"; do
		[[ -f "${f}" ]] && printf '%s\n' "${f}"
	done
	shopt -u nullglob
}

human_size() {
	local bytes="$1"
	awk -v b="${bytes}" 'BEGIN {
		if (b >= 1073741824) printf "%.2f GiB", b / 1073741824;
		else if (b >= 1048576) printf "%.1f MiB", b / 1048576;
		else if (b >= 1024) printf "%.1f KiB", b / 1024;
		else printf "%d B", b;
	}'
}

profile_desc() {
	case "$1" in
		cldlite) echo "CLDLite — KDE Plasma 6 Lite (Qt6-only, Krita 6, LibreOffice)" ;;
		cldo)    echo "CLDO — OpenBox (X11, greetd/tuigreet, tint2, jgmenu)" ;;
		cldlwc)  echo "CLDLWC — Labwc (Wayland, greetd/tuigreet, waybar, auto-hide dock, rofi)" ;;
		*)       echo "$1" ;;
	esac
}

##
# 1. Publish latest builds to Cloudflare R2
##
publish_r2() {
	if ! command -v rclone >/dev/null 2>&1; then
		echo "Error: 'rclone' is required for Cloudflare R2 upload (emerge net-misc/rclone)." >&2
		exit 1
	fi

	STAGE_DIR=$(mktemp -d /tmp/rodioncl-r2-stage.XXXXXX)
	trap 'rm -rf "${STAGE_DIR}"' EXIT

	local total_bytes=0
	local sha_lines=()

	for prof in ${PROFILES}; do
		local iso="${LATEST_ISO[${prof}]:-}"
		[[ -z "${iso}" ]] && continue
		while IFS= read -r f; do
			ln -s "${f}" "${STAGE_DIR}/$(basename "${f}")"
			local sz
			sz=$(stat -c '%s' "${f}")
			total_bytes=$((total_bytes + sz))
		done < <(collect_sidecars "${iso}")

		if [[ ${MAKE_SHA256} -eq 1 ]]; then
			local iso_name
			iso_name=$(basename "${iso}")
			if [[ -f "${iso}.sha256" ]]; then
				sha_lines+=("$(head -n 1 "${iso}.sha256")")
			elif [[ ${DRY_RUN} -eq 1 ]]; then
				sha_lines+=("(dry-run)  ${iso_name}")
			else
				echo "Calculating SHA256 for ${iso_name}..."
				local sum
				sum=$(sha256sum "${iso}" | awk '{print $1}')
				sha_lines+=("${sum}  ${iso_name}")
			fi
		fi
	done

	if [[ ${MAKE_SHA256} -eq 1 && ${#sha_lines[@]} -gt 0 ]]; then
		printf '%s\n' "${sha_lines[@]}" > "${STAGE_DIR}/SHA256SUMS"
	fi

	if [[ ${MAKE_INDEX} -eq 1 ]]; then
		local updated_utc
		updated_utc=$(date -u '+%Y-%m-%d %H:%M UTC')
		{
			cat <<HTML_HEAD
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>RodionCL — Calculate Linux Custom Builds</title>
<style>
  :root { color-scheme: dark; }
  body { font-family: system-ui, -apple-system, sans-serif; background: #14141f; color: #cdd6f4; max-width: 860px; margin: 2rem auto; padding: 0 1rem; line-height: 1.5; }
  h1 { margin-bottom: 0.25rem; color: #ffffff; }
  .meta { color: #9399b2; font-size: 0.9rem; margin-bottom: 1.5rem; }
  .card { background: #1e1e2e; border: 1px solid #313244; border-radius: 10px; padding: 1rem 1.25rem; margin-bottom: 1rem; }
  .card h2 { margin: 0 0 0.35rem 0; font-size: 1.1rem; color: #89b4fa; }
  .links { display: flex; flex-wrap: wrap; gap: 0.6rem; margin-top: 0.6rem; align-items: center; }
  a.btn { display: inline-block; background: #3b5998; color: #fff; text-decoration: none; padding: 0.45rem 0.9rem; border-radius: 6px; font-weight: 600; }
  a.btn:hover { background: #4964bc; }
  a.sub { color: #a6adc8; text-decoration: none; font-size: 0.9rem; border: 1px solid #313244; padding: 0.35rem 0.7rem; border-radius: 6px; }
  a.sub:hover { color: #fff; border-color: #4964bc; }
  .size { color: #a6adc8; font-size: 0.9rem; }
  footer { margin-top: 2rem; color: #9399b2; font-size: 0.85rem; }
  footer a { color: #89b4fa; }
</style>
</head>
<body>
<h1>RodionCL — Calculate Linux ISO Builds</h1>
<div class="meta">Latest images only · Updated: ${updated_utc} · <a href="https://github.com/RodionD/RodionCL" style="color:#89b4fa">GitHub Repository</a></div>
HTML_HEAD
			for prof in ${PROFILES}; do
				local iso="${LATEST_ISO[${prof}]:-}"
				[[ -z "${iso}" ]] && continue
				local iso_name sz_h desc base_no_ext
				iso_name=$(basename "${iso}")
				sz_h=$(human_size "$(stat -c '%s' "${iso}")")
				desc=$(profile_desc "${prof}")
				base_no_ext="${iso%.iso}"
				echo "<div class=\"card\">"
				echo "  <h2>${desc}</h2>"
				echo "  <div class=\"links\">"
				echo "    <a class=\"btn\" href=\"${iso_name}\">Download ${iso_name}</a>"
				echo "    <span class=\"size\">${sz_h}</span>"
				shopt -s nullglob
				local side
				for side in "${iso}".* "${base_no_ext}.list"; do
					if [[ -f "${side}" ]]; then
						local sname
						sname=$(basename "${side}")
						echo "    <a class=\"sub\" href=\"${sname}\">${sname##*.}</a>"
					fi
				done
				shopt -u nullglob
				echo "  </div>"
				echo "</div>"
			done
			if [[ ${MAKE_SHA256} -eq 1 && -f "${STAGE_DIR}/SHA256SUMS" ]]; then
				echo "<p>Verify downloads: <a href=\"SHA256SUMS\" style=\"color:#89b4fa\">SHA256SUMS</a> (<code>sha256sum -c --ignore-missing SHA256SUMS</code>)</p>"
			fi
			echo "<footer>Hosted on Cloudflare R2 · <a href=\"https://github.com/RodionD/RodionCL\">RodionD/RodionCL</a></footer>"
			echo "</body></html>"
		} > "${STAGE_DIR}/index.html"
	fi

	echo ""
	echo "=== Syncing latest builds to Cloudflare R2 (${R2_REMOTE}:${R2_BUCKET}) ==="
	echo "Staged total size: $(human_size "${total_bytes}")"
	local rclone_args=(
		sync
		--copy-links
		--delete-before
		--progress
		--transfers 2
		--s3-chunk-size 64M
		--s3-upload-concurrency 4
	)
	if [[ ${DRY_RUN} -eq 1 ]]; then
		rclone_args+=(--dry-run)
	fi

	rclone "${rclone_args[@]}" "${STAGE_DIR}/" "${R2_REMOTE}:${R2_BUCKET}/"
	echo "Public download page: ${R2_PUBLIC_URL}/index.html"
}

##
# 2. Archive to Synology NAS and retain latest NAS_KEEP copies per profile
##
publish_nas() {
	if [[ -z "${NAS_DEST}" ]]; then
		echo ""
		echo "Skipping NAS sync (NAS_DEST is not set)."
		return 0
	fi
	if ! command -v rsync >/dev/null 2>&1; then
		echo "Error: 'rsync' is required for NAS archive sync." >&2
		exit 1
	fi

	echo ""
	echo "=== Archiving latest builds to NAS (${NAS_DEST}, keep ${NAS_KEEP}/profile) ==="

	local files_to_copy=()
	for prof in ${PROFILES}; do
		local iso="${LATEST_ISO[${prof}]:-}"
		[[ -z "${iso}" ]] && continue
		while IFS= read -r f; do
			files_to_copy+=("${f}")
		done < <(collect_sidecars "${iso}")
	done

	local rsync_args=(-avh --progress --partial)
	if [[ ${DRY_RUN} -eq 1 ]]; then
		rsync_args+=(--dry-run)
	fi

	# Detect SSH target (user@host:/path or host:/path) vs local mount (/mnt/...)
	if [[ "${NAS_DEST}" == *:* ]]; then
		local ssh_target="${NAS_DEST%%:*}"
		local remote_dir="${NAS_DEST#*:}"
		rsync_args+=(-e "ssh -p ${NAS_SSH_PORT}")

		if [[ ${DRY_RUN} -eq 0 ]]; then
			ssh -p "${NAS_SSH_PORT}" "${ssh_target}" "mkdir -p $(printf '%q' "${remote_dir}")"
		fi
		rsync "${rsync_args[@]}" "${files_to_copy[@]}" "${NAS_DEST%/}/"

		echo "Pruning old NAS builds (keeping newest ${NAS_KEEP} per profile)..."
		ssh -p "${NAS_SSH_PORT}" "${ssh_target}" \
			"REMOTE_DIR=$(printf '%q' "${remote_dir}") PROFILES=$(printf '%q' "${PROFILES}") KEEP=$(printf '%q' "${NAS_KEEP}") DRY_RUN=$(printf '%q' "${DRY_RUN}") sh -s" <<'REMOTE_PRUNE'
set -eu
for prof in $PROFILES; do
	list=$(ls -1 "${REMOTE_DIR}/${prof}"-*-x86_64.iso 2>/dev/null | sort -V || true)
	[ -z "$list" ] && continue
	total=$(printf '%s\n' "$list" | wc -l)
	if [ "$total" -gt "$KEEP" ]; then
		del_count=$((total - KEEP))
		printf '%s\n' "$list" | head -n "$del_count" | while IFS= read -r old_iso; do
			base="${old_iso%.iso}"
			for f in "$old_iso" "${old_iso}".* "${base}.list"; do
				[ -f "$f" ] || continue
				if [ "$DRY_RUN" = "1" ]; then
					echo "[dry-run] would remove from NAS: $f"
				else
					echo "Removing old NAS file: $f"
					rm -f -- "$f"
				fi
			done
		done
	fi
done
REMOTE_PRUNE
	else
		if [[ ${DRY_RUN} -eq 0 ]]; then
			mkdir -p "${NAS_DEST}"
		fi
		rsync "${rsync_args[@]}" "${files_to_copy[@]}" "${NAS_DEST%/}/"

		echo "Pruning old NAS builds (keeping newest ${NAS_KEEP} per profile)..."
		for prof in ${PROFILES}; do
			local list total del_count
			list=$(find "${NAS_DEST}" -maxdepth 1 -type f -name "${prof}-*-x86_64.iso" 2>/dev/null | sort -V || true)
			[[ -z "${list}" ]] && continue
			total=$(printf '%s\n' "${list}" | wc -l)
			if [[ ${total} -gt ${NAS_KEEP} ]]; then
				del_count=$((total - NAS_KEEP))
				while IFS= read -r old_iso; do
					local base="${old_iso%.iso}"
					shopt -s nullglob
					local f
					for f in "${old_iso}" "${old_iso}".* "${base}.list"; do
						[[ -f "${f}" ]] || continue
						if [[ ${DRY_RUN} -eq 1 ]]; then
							echo "[dry-run] would remove from NAS: ${f}"
						else
							echo "Removing old NAS file: ${f}"
							rm -f -- "${f}"
						fi
					done
					shopt -u nullglob
				done < <(printf '%s\n' "${list}" | head -n "${del_count}")
			fi
		done
	fi
}

if [[ ${DO_R2} -eq 1 ]]; then
	publish_r2
fi

if [[ ${DO_NAS} -eq 1 ]]; then
	publish_nas
fi

echo ""
echo "Done."
