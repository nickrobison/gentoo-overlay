# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI="8"

ETYPE="sources"
K_SECURITY_UNSUPPORTED="1"
K_WANT_GENPATCHES="base extras"

# genpatches release for this series (auto-detected by scripts/bump-surface-sources.sh)
K_GENPATCHES_VER="8"

# linux-surface patchset, pinned to an upstream commit.
# Bumped together with PV by scripts/bump-surface-sources.sh.
LINUX_SURFACE_COMMIT="3c4b467134a90e07f8e444762bac0bf4be1d315e"
LINUX_SURFACE_URI="https://github.com/linux-surface/linux-surface/archive/${LINUX_SURFACE_COMMIT}.tar.gz"

inherit check-reqs kernel-2
detect_version
detect_arch

DESCRIPTION="Gentoo kernel sources with the linux-surface patchset"
HOMEPAGE="https://github.com/linux-surface/linux-surface"

SRC_URI="
	${KERNEL_URI}
	${GENPATCHES_URI}
	${ARCH_URI}
	${LINUX_SURFACE_URI} -> linux-surface-${LINUX_SURFACE_COMMIT}.tar.gz
"

KEYWORDS="~amd64 ~arm64 ~x86"

pkg_pretend() {
	CHECKREQS_DISK_BUILD="4G"
	check-reqs_pkg_pretend
}

src_prepare() {
	# kernel-2's src_unpack only unpacks the kernel tarball itself;
	# unpack the pinned linux-surface patchset ourselves.
	cd "${WORKDIR}" || die
	unpack linux-surface-${LINUX_SURFACE_COMMIT}.tar.gz

	# back into the kernel tree: patches apply with -p1 from ${S}
	cd "${S}" || die

	# Surface patches straight from the pinned upstream tarball.
	# [0-9]* keeps the numbered patchset (applied in sorted order)
	# and skips the BASE marker file.
	eapply "${WORKDIR}/linux-surface-${LINUX_SURFACE_COMMIT}/patches/${KV_MAJOR}.${KV_MINOR}/"[0-9]*.patch

	# ${PATCHES[@]} (none here) + user patches from /etc/portage/patches
	kernel-2_src_prepare

	rm -f "${S}/tools/testing/selftests/tc-testing/action-ebpf"
}

pkg_setup() {
	ewarn "${PN} is *not* supported by the Gentoo Kernel Project in any way."
	ewarn "If you need support, please contact the overlay maintainer directly."
	ewarn "Do *not* open bugs in Gentoo's bugzilla about the patchset."
}

pkg_postinst() {
	kernel-2_pkg_postinst
	einfo "For more info on this patchset, see:"
	einfo "${HOMEPAGE}"
}

pkg_postrm() {
	kernel-2_pkg_postrm
}
