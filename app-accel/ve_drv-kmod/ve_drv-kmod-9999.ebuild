
EAPI=8

inherit autotools git-r3 linux-mod-r1

DESCRIPTION="NEC Aurora VE-DRV Kernel Module"
HOMEPAGE="https://github.com/veos-sxarr-NEC/ve_drv-kmod"
EGIT_REPO_URI="https://github.com/veos-sxarr-NEC/ve_drv-kmod.git"

LICENSE="GPL-2"
SLOT="0"

DEPEND="app-accel/vp-kmod"
# The driver request_firmware()s the SBus/SerDes images at card init.
RDEPEND="${DEPEND} sys-firmware/ve-firmware"

VE_PREFIX="/opt/nec/ve/veos"

PATCHES=(
	"${FILESDIR}"/0001-Makefile-am-Gentoo-port-build-fixes.patch
	"${FILESDIR}"/0002-main-c-const-dev_uevent-and-file-local-helpers.patch
	"${FILESDIR}"/0003-mmap-c-upstream-kernel-compat-instead-of-RHEL-macros.patch
	"${FILESDIR}"/0004-kmod-make-file-local-helpers-static-GCC16.patch
	# After the Gen3 FW update the VE1 self-restarts its PCIe interface;
	# upstream checks VendorID once a couple of seconds later and SBRs
	# to Gen1 on failure. Cards that take longer to reappear get
	# stranded at Gen1 -- poll instead (uses wait_after_vereset_sec).
	"${FILESDIR}"/0005-main-c-poll-pci-link-after-fw-update-restart.patch
	# Optional fail-closed guard for reset/FW update and link retraining.
	# Default is 0; enable at module load with disable_link_recovery=1.
	"${FILESDIR}"/0006-add-disable-link-recovery-guard.patch
	# Diagnose the post-SerDes VMC SPI-notify NMI window. Default is 0;
	# level 1 skips only the execute write, level 2 skips all notify writes.
	# Both preserve the upstream 2-second delay for comparable timing.
	"${FILESDIR}"/0007-add-skip-vmc-fw-notify.patch
	# Default-off VE1 probe-stage isolation. Stages 1-3 stop before SBus,
	# after SBus, or after SerDes, before VMC notify or Gen3 retraining.
	# Armed mode blocks reset/recovery and requires skip_fw_update=0,
	# disable_link_recovery=0, skip_vmc_fw_notify=0. Probe failure can leave
	# the module registered; use a reboot between stages, never a blind unload.
	"${FILESDIR}"/0008-add-ve1-fw-stage-isolation.patch
	# Stage 4 performs the VMC setup writes, waits two seconds, logs SPI
	# control and link state, then stops before SPI execute or Gen3 retraining.
	# Default is 0; no execute-stage test is included.
	"${FILESDIR}"/0009-add-ve1-fw-stage4-setup.patch
)

src_prepare() {
	default
	eautoreconf
}

src_configure() {
	local myconf=(
		--prefix="${VE_PREFIX}"
		--includedir="${EPREFIX}/usr/include"
		# Upstream turns this into MODULE_INFO(release) as "_<id>" and the
		# module load banner. Its own mkrpm.sh uses a build timestamp; for a
		# live ebuild the commit is deterministic and more useful.
		--with-release-id="${EGIT_VERSION:0:8}"
		# configure.ac defaults KERNEL to `uname -r`, which can differ from
		# the kernel being emerged for (e.g. @module-rebuild across a kernel
		# upgrade). That derails both KERNEL_SRC and KERNEL_MOD, and then
		# modules_post_process finds nothing under ${ED}/lib/modules/${KV_FULL}.
		--with-kernel="${KV_FULL}"
		# configure.ac defaults SYSTEMD_UNITDIR to ${prefix}/lib/systemd/system,
		# which with our prefix lands in /opt and is invisible to systemd.
		# Upstream's RPM passes %{_unitdir} the same way.
		--with-systemd-unitdir="${EPREFIX}/usr/lib/systemd/system"
	)

	econf "${myconf[@]}"
}

src_compile() {
	# Upstream Makefile hardcodes KERNEL_SRC=/lib/modules/$KERNEL/build, which
	# only exists once the kernel's modules are installed. linux-mod-r1 has
	# already resolved the actual (possibly split) build tree as KV_OUT_DIR and
	# verified its Module.symvers, so build against that instead.
	emake "${MODULES_MAKEARGS[@]}" KERNEL_SRC="${KV_OUT_DIR}"
}

src_install() {
	emake "${MODULES_MAKEARGS[@]}" KERNEL_SRC="${KV_OUT_DIR}" \
		DESTDIR="${ED}" install
	modules_post_process
}

pkg_postinst() {
	linux-mod-r1_pkg_postinst
}
