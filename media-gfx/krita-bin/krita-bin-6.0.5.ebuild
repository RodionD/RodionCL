# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit desktop xdg

MY_PN="krita"
DESCRIPTION="Free digital painting application (official KDE AppImage unpacked)"
HOMEPAGE="https://krita.org/"
SRC_URI="https://download.kde.org/stable/krita/${PV}/${MY_PN}-${PV}-x86_64.AppImage"

S="${WORKDIR}"

LICENSE="GPL-3"
SLOT="0"
KEYWORDS="amd64"
RESTRICT="mirror strip"

RDEPEND="
	!media-gfx/krita
	media-libs/fontconfig
	media-libs/freetype
	media-libs/libglvnd
	sys-libs/zlib
	x11-libs/libX11
	x11-libs/libXext
	x11-libs/libXi
"

QA_PREBUILT="opt/${MY_PN}/*"

src_unpack() {
	cp "${DISTDIR}/${A}" "${WORKDIR}/${A}" || die
	chmod +x "${WORKDIR}/${A}" || die
	"${WORKDIR}/${A}" --appimage-extract >/dev/null || die "Failed to extract AppImage"
	rm -f "${WORKDIR}/${A}" || die
}

src_install() {
	local dest="/opt/${MY_PN}"

	dodir "${dest}"
	cp -a "${WORKDIR}/squashfs-root/." "${ED}${dest}/" || die
	chmod 0755 "${ED}${dest}/AppRun" || die

	dodir /usr/bin
	cat > "${ED}/usr/bin/${MY_PN}" <<-EOF || die
		#!/bin/sh
		exec ${dest}/AppRun "\$@"
	EOF
	fperms 0755 "/usr/bin/${MY_PN}"

	domenu "${WORKDIR}"/squashfs-root/usr/share/applications/*.desktop

	local size
	for size in 16x16 22x22 32x32 48x48 64x64 128x128 256x256 512x512 1024x1024; do
		if [[ -f "${WORKDIR}/squashfs-root/usr/share/icons/hicolor/${size}/apps/krita.png" ]]; then
			insinto "/usr/share/icons/hicolor/${size}/apps"
			doins "${WORKDIR}/squashfs-root/usr/share/icons/hicolor/${size}/apps/krita.png"
		fi
		if [[ -f "${WORKDIR}/squashfs-root/usr/share/icons/hicolor/${size}/mimetypes/application-x-krita.png" ]]; then
			insinto "/usr/share/icons/hicolor/${size}/mimetypes"
			doins "${WORKDIR}/squashfs-root/usr/share/icons/hicolor/${size}/mimetypes/application-x-krita.png"
		fi
	done
}
