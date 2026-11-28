#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
#
# bump-surface-sources.sh -- manage sys-kernel/surface-sources in this overlay.
#
# - pins the latest linux-surface upstream commit (the patchset we carry)
# - picks the latest stable kernel.org release of that series
# - picks the newest genpatches release for that series (from gentoo distfiles)
# - (re)renders sys-kernel/surface-sources/surface-sources-<version>.ebuild
# - regenerates the package Manifest
#
# Older ebuilds are kept for rollback; prune them manually when satisfied.
#
# Usage:
#   scripts/bump-surface-sources.sh [options]
#
# Options:
#   --series X.Y     kernel series to target (default: newest series upstream)
#   --version X.Y.Z  kernel version (default: latest stable of the series)
#   --commit SHA     linux-surface commit to pin (default: upstream HEAD)
#   --genpatches N   genpatches version (default: auto-detect)
#   --git-commit     git-add + commit the result when done
#   -h, --help       show this help
#
# Requirements: git, curl, python3, and pkgdev (or repoman) for the Manifest.

set -euo pipefail

UPSTREAM_GIT="https://github.com/linux-surface/linux-surface.git"
UPSTREAM_API="https://api.github.com/repos/linux-surface/linux-surface"
RELEASES_JSON="https://www.kernel.org/releases.json"
GENPATCHES_DIR="https://distfiles.gentoo.org/pub/proj/kernel/genpatches"

SERIES=""
VERSION=""
GPATCHES=""
LS_COMMIT=""
GIT_COMMIT=0

say() { printf '>>> %s\n' "$*"; }
die() { printf '!!! %s\n' "$*" >&2; exit 1; }
usage() {
	cat <<'EOF'
bump-surface-sources.sh -- manage sys-kernel/surface-sources in this overlay.

- pins the latest linux-surface upstream commit (the patchset we carry)
- picks the latest stable kernel.org release of that series
- picks the newest genpatches release for that series (from gentoo distfiles)
- (re)renders sys-kernel/surface-sources/surface-sources-<version>.ebuild
- regenerates the package Manifest

Older ebuilds are kept for rollback; prune them manually when satisfied.

Usage:
  scripts/bump-surface-sources.sh [options]

Options:
  --series X.Y     kernel series to target (default: newest series upstream)
  --version X.Y.Z  kernel version (default: latest stable of the series)
  --commit SHA     linux-surface commit to pin (default: upstream HEAD)
  --genpatches N   genpatches version (default: auto-detect)
  --git-commit     git-add + commit the result when done
  -h, --help       show this help

Requirements: git, curl, python3, and pkgdev (or repoman) for the Manifest.
EOF
	exit 0
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
	usage
fi

while [[ $# -gt 0 ]]; do
	case "$1" in
		--series) SERIES="${2:?--series needs a value}"; shift 2 ;;
		--version) VERSION="${2:?--version needs a value}"; shift 2 ;;
		--commit) LS_COMMIT="${2:?--commit needs a value}"; shift 2 ;;
		--genpatches) GPATCHES="${2:?--genpatches needs a value}"; shift 2 ;;
		--git-commit) GIT_COMMIT=1; shift ;;
		-h|--help) usage ;;
		*) die "unknown option: $1 (see --help)" ;;
	esac
done

for dep in git curl python3; do
	command -v "${dep}" >/dev/null || die "missing dependency: ${dep}"
done

REPO_ROOT="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
PKG_DIR="${REPO_ROOT}/sys-kernel/surface-sources"

# --- 1. pinned upstream commit ---------------------------------------------

if [[ -z ${LS_COMMIT} ]]; then
	say "resolving latest linux-surface commit ..."
	LS_COMMIT="$(git ls-remote "${UPSTREAM_GIT}" HEAD | cut -f1)"
	[[ ${LS_COMMIT} =~ ^[0-9a-f]{40}$ ]] || die "could not resolve upstream HEAD"
fi

# --- 2. kernel series --------------------------------------------------------

if [[ -z ${SERIES} ]]; then
	say "detecting newest patch series upstream ..."
	SERIES="$(curl -fsSL "${UPSTREAM_API}/contents/patches" | python3 -c '
import json, re, sys
entries = json.load(sys.stdin)
dirs = [e["name"] for e in entries if e.get("type") == "dir"]
series = [d for d in dirs if re.fullmatch(r"\d+\.\d+", d)]
if not series:
    sys.exit("no patch series found upstream")
print(max(series, key=lambda s: [int(x) for x in s.split(".")]))
	')" || die "failed to list upstream patches (rate-limited? try again)"
fi

# --- 3. latest stable kernel of that series ----------------------------------

if [[ -z ${VERSION} ]]; then
	say "looking up latest stable ${SERIES}.x on kernel.org ..."
	VERSION="$(curl -fsSL "${RELEASES_JSON}" | SERIES="${SERIES}" python3 -c '
import json, os, sys
series = os.environ["SERIES"]
rel = [r["version"] for r in json.load(sys.stdin)["releases"]
       if r["version"].startswith(series + ".") and "rc" not in r["version"]]
if not rel:
    sys.exit(f"no stable release for series {series}")
rel.sort(key=lambda v: [int(x) for x in v.split(".")])
print(rel[-1])
	')" || die "failed to find a stable ${SERIES}.x release"
fi

EBUILD="${PKG_DIR}/surface-sources-${VERSION}.ebuild"
say "target: surface-sources-${VERSION} (series ${SERIES})"

# sanity: upstream must actually carry patches for this series
PATCH_COUNT="$(curl -fsSL "${UPSTREAM_API}/contents/patches/${SERIES}" \
	| python3 -c '
import json, re, sys
files = [e["name"] for e in json.load(sys.stdin) if e.get("type") == "file"]
patches = [f for f in files if re.fullmatch(r"\d{4}-.+\.patch", f)]
print(len(patches))
')" || die "failed to list patches/patches/${SERIES}"
[[ ${PATCH_COUNT} -gt 0 ]] || die "upstream has no numbered patches for series ${SERIES}"
say "carrying ${PATCH_COUNT} patches from upstream ${SERIES}"

# --- 4. newest genpatches release for the series ------------------------------

if [[ -z ${GPATCHES} ]]; then
	say "detecting newest genpatches release for ${SERIES} ..."
	GPATCHES=1
	while curl -fsSI -o /dev/null \
		"${GENPATCHES_DIR}/genpatches-${SERIES}-$((GPATCHES + 1)).base.tar.xz"; do
		GPATCHES=$((GPATCHES + 1))
	done
fi
say "genpatches: ${SERIES}-${GPATCHES}"

# --- 5. render the ebuild ------------------------------------------------------

mkdir -p "${PKG_DIR}"
cat > "${EBUILD}" <<'TEMPLATE'
# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI="8"

ETYPE="sources"
K_SECURITY_UNSUPPORTED="1"
K_WANT_GENPATCHES="base extras"

# genpatches release for this series (auto-detected by scripts/bump-surface-sources.sh)
K_GENPATCHES_VER="@GPATCHES@"

# linux-surface patchset, pinned to an upstream commit.
# Bumped together with PV by scripts/bump-surface-sources.sh.
LINUX_SURFACE_COMMIT="@COMMIT@"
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
TEMPLATE
sed -e "s/@GPATCHES@/${GPATCHES}/g" -e "s/@COMMIT@/${LS_COMMIT}/g" -i "${EBUILD}"
say "wrote ${EBUILD}"
say "  kernel ${VERSION} + genpatches ${SERIES}-${GPATCHES} + linux-surface @ ${LS_COMMIT:0:12}"

# --- 6. Manifest ---------------------------------------------------------------

say "regenerating Manifest (fetches distfiles for every ebuild in the package) ..."
if command -v pkgdev >/dev/null; then
	(cd "${PKG_DIR}" && pkgdev manifest)
elif command -v repoman >/dev/null; then
	(cd "${PKG_DIR}" && repoman manifest)
else
	die "need pkgdev or repoman to regenerate the Manifest"
fi

# --- 7. report / commit --------------------------------------------------------

git -C "${REPO_ROOT}" status --short -- sys-kernel/surface-sources scripts/bump-surface-sources.sh || true

if [[ ${GIT_COMMIT} == 1 ]]; then
	git -C "${REPO_ROOT}" add -- sys-kernel/surface-sources scripts/bump-surface-sources.sh
	git -C "${REPO_ROOT}" commit -m \
		"sys-kernel/surface-sources: add ${VERSION} (linux-surface @ ${LS_COMMIT:0:12})"
	say "committed"
fi

say "done."