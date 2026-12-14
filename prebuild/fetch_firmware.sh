#!/usr/bin/env bash
# prebuild/fetch_firmware.sh
#
# Downloads, verifies and extracts Krux firmware binaries for all supported
# devices into src/utils/firmware/<version>/.
#
# This script replaces the Python/requests-based prebuild/fetch_firmware.py
# for the download step. Signature verification still requires the
# cryptography Python package (uv sync --extra builder).
#
# Required tools (must be available in PATH):
#   curl       - download files
#   unzip      - extract firmware zip
#   python     - (optional and mandatory for windows on CI): falls back to
#                python's zipfile, via `python` or `python3`, when missing
#                Git for Windows that was dropped unzip in 2.56.1.windows.2)
#   sha256sum  (Linux) or shasum (macOS) - SHA256 checksum verification
#   openssl    - ECDSA signature verification
#
# Verification fails closed: if sha256sum/shasum or openssl are missing the
# script aborts. Pass --allow-unverified to downgrade that to a warning and
# continue without the affected verification step. Such a run extracts the
# firmware but does not write src/utils/firmware_hashes.py, so .ci/create-spec.py
# refuses to build from it: only a verified release can become an installer
# whose flash screen reports the firmware as matching its build-time hash.
#
# After extraction, each device's kboot.kfpkg SHA256 is printed in the same
# "device: hash" format as selfcustody/krux's reproducibility.py, so the
# embedded binaries can be cross-checked against independently reproduced
# builds. The same hashes are also generated into src/utils/firmware_hashes.py,
# which the app re-checks before flashing — the build-time proof would
# otherwise stop here and never reach the user running the packaged app.
#
# Usage:
#   bash prebuild/fetch_firmware.sh [--allow-unverified]
#
# From the project root (recommended):
#   uv run poe fetch-firmware [--allow-unverified]

set -euo pipefail

# ── Configuration ────────────────────────────────────────────────────────────
ALLOW_UNVERIFIED=0
VERIFICATION_SKIPPED=0
FIRMWARE_VERSION="v26.11.0"
BASE_URL="https://github.com/selfcustody/krux/releases/download/${FIRMWARE_VERSION}"
ZIP_NAME="krux-${FIRMWARE_VERSION}.zip"

# Since v26.09.0 the zip is no longer signed directly and the release carries a
# SHA256SUMS listing the zip -- and ATTESTATION.txt -- signed with the selfcustody's
# maintainer key as SHA256SUMS.sig. SHA256SUMS.asc next to it is the release manager's
# personal GPG signature over the same file — not the pinned key, and not
# something openssl can verify — so it is deliberately not used here.
SHA256_NAME="SHA256SUMS"
SIG_NAME="SHA256SUMS.sig"
PEM_NAME="selfcustody.pem"
MANIFEST_NAME="SHA256SUMS"
HASHES_MODULE="src/utils/firmware_hashes.py"
ZIP_PYTHON=""
VALID_DEVICES=(
    "m5stickv"
    "amigo"
    "dock"
    "bit"
    "yahboom"
    "cube"
    "wonder_mv"
    "tzt"
    "embed_fire"
    "wonder_k"
)

# Paths relative to project root
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "${SCRIPT_DIR}")"
LANDING_DIR="${ROOT_DIR}/.firmware_download/${FIRMWARE_VERSION}"
PACKING_DIR="${ROOT_DIR}/src/utils/firmware/${FIRMWARE_VERSION}"

# selfcustody's public key, committed to this repository rather than fetched.
# It used to be downloaded from the main branch of selfcustody/krux on every
# run, which made the signature check self-referential: whoever supplied the
# release also supplied the key it was verified against, and a pre-seeded
# landing directory holding an attacker's zip, signature and key passed while
# reporting "Signature is valid". Pinning it here means the trust anchor ships
# with the code, is reviewed in pull requests, and does not move when a branch
# does.
PINNED_PEM="${ROOT_DIR}/${PEM_NAME}"

# ── Helpers ──────────────────────────────────────────────────────────────────

info()  { printf '  [ok]   %s\n' "$*"; }
warn()  { printf '  [warn] %s\n' "$*" >&2; }
skip()  { printf '  [skip] %s\n' "$*"; }
step()  { printf '\n[%s]\n' "$*"; }
die()   { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

_require_cmd() {
    command -v "$1" &>/dev/null || die "'$1' not found in PATH. Please install it."
}

_require_unzip_or_python() {
    command -v unzip &>/dev/null && return

    local candidate
    for candidate in python python3; do
        if "${candidate}" -c 'import sys; sys.exit(sys.version_info[0] < 3)' &>/dev/null; then
            ZIP_PYTHON="${candidate}"
            warn "unzip not found in PATH, extracting with ${candidate}'s zipfile"
            return
        fi
    done
    die "neither 'unzip' nor a working 'python'/'python3' found in PATH. Please install one of them."
}

_zip_has_entry() {
    local zip_path="$1"
    local zip_entry="$2"

    if [[ -z "${ZIP_PYTHON}" ]]; then
        unzip -l "${zip_path}" "${zip_entry}" &>/dev/null
    else
        "${ZIP_PYTHON}" -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).getinfo(sys.argv[2])' \
            "${zip_path}" "${zip_entry}" \
            &>/dev/null
    fi
}

_zip_extract_entry() {
    local zip_path="$1"
    local zip_entry="$2"
    local dest_path="$3"

    if [[ -z "${ZIP_PYTHON}" ]]; then
        unzip -p "${zip_path}" "${zip_entry}" > "${dest_path}"
    else
        "${ZIP_PYTHON}" -c '
import shutil, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z, z.open(sys.argv[2]) as src, open(sys.argv[3], "wb") as dest:
    shutil.copyfileobj(src, dest)
' "${zip_path}" "${zip_entry}" "${dest_path}"
    fi
}

_download() {
    local url="$1"
    local dest="$2"
    local name
    name="$(basename "${dest}")"

    # A file already in the landing directory is reused rather than fetched
    # again, which only holds because every one of them is re-verified on each
    # run against the committed public key. A SHA256SUMS planted here cannot
    # be signed for, and a zip that does not match the signed SHA256SUMS is
    # rejected, so neither survives to extraction. The key
    # itself is never downloaded — see PINNED_PEM. Under --allow-unverified
    # that guarantee is gone, along with every other one.
    if [[ -f "${dest}" ]]; then
        skip "${name} already downloaded (will be re-verified)"
        return
    fi

    printf '  [download] %s\n' "${url}"
    curl --fail --silent --show-error --location --output "${dest}" "${url}" \
        || die "Failed to download ${url}"
    info "saved to ${dest}"
}

# ── Verification ─────────────────────────────────────────────────────────────

# Since the 2026 Coldcard incident, some users may want to verify everything
# themselves but lack a full OS setup with the required tools. We do not
# recommend --allow-unverified, but you can run it locally with
# `uv run poe fetch-firmware --allow-unverified` if you find yourself in
# trouble and do not know what to do. Any attempt to add --allow-unverified
# to CI (e.g. via a PR) will be CLOSED.
#
# Skipping a check is recorded rather than only warned about: _kfpkg_hashes
# will not write the hash table the packaged app checks before flashing, so
# the run can still produce firmware to use locally but cannot produce a
# build that certifies a zip nobody verified.
_missing_tool() {
    local tool="$1"
    local what="$2"

    if [[ "${ALLOW_UNVERIFIED}" -eq 1 ]]; then
        warn "${tool} not found — skipping ${what} (--allow-unverified)"
        VERIFICATION_SKIPPED=1
        return 0
    fi
    die "${tool} not found — refusing to continue without ${what}.
Install ${tool}, or re-run with --allow-unverified to skip this check."
}

_sha256_of() {
    local file_path="$1"

    if command -v sha256sum &>/dev/null; then
        sha256sum "${file_path}" | awk '{print $1}' | tr '[:upper:]' '[:lower:]'
    elif command -v shasum &>/dev/null; then
        shasum -a 256 "${file_path}" | awk '{print $1}' | tr '[:upper:]' '[:lower:]'
    fi
}

_verify_sha256() {
    local zip_path="$1"
    local sha256_path="$2"

    if ! command -v sha256sum &>/dev/null && ! command -v shasum &>/dev/null; then
        _missing_tool "sha256sum/shasum" "SHA256 verification"
        return
    fi

    step "verify SHA256 checksum"

    # SHA256SUMS lists more than the zip, so only its line is taken and taking
    # the first column of every line compares the zip against all of them
    # joined together -- which can never match. Anything but exactly one
    # well-formed entry for the zip is refused rather than guessed at.
    local expected
    expected=$(awk -v f="${ZIP_NAME}" '
        $2 == f || $2 == "*" f { n++; h = $1 }
        END { if (n == 1) print h }' "${sha256_path}" | tr '[:upper:]' '[:lower:]')

    [[ "${expected}" =~ ^[0-9a-f]{64}$ ]] \
        || die "expected exactly one SHA256 entry for ${ZIP_NAME} in ${SHA256_NAME}"

    local actual
    actual=$(_sha256_of "${zip_path}")

    if [[ "${actual}" != "${expected}" ]]; then
        die "SHA256 mismatch!
  expected: ${expected}
  got:      ${actual}"
    fi
    info "SHA256 matches: ${actual}"
}

_verify_signature() {
    local signed_path="$1"
    local sig_path="$2"
    local pem_path="$3"

    if ! command -v openssl &>/dev/null; then
        _missing_tool "openssl" "ECDSA signature verification"
        return
    fi

    step "verify ECDSA signature"
    openssl dgst -sha256 -verify "${pem_path}" -signature "${sig_path}" "${signed_path}" \
        || die "Signature verification failed!"
    info "Signature is valid"
}

# ── Extraction ────────────────────────────────────────────────────────────────

_extract_kfpkg() {
    local zip_path="$1"

    step "extract kboot.kfpkg files"
    mkdir -p "${PACKING_DIR}"

    # Everything the previous run left behind is removed first, so what gets
    # embedded and hashed can only have come out of the zip verified above.
    # This used to skip extraction when a .kfpkg was already present, which
    # meant a file placed here beforehand — by hand, or by a merged pull
    # request, since this directory is gitignored — survived untouched while
    # the script reported "SHA256 matches" and "Signature is valid" for a
    # release it never wrote. _kfpkg_hashes then recorded that file's hash as
    # the reference the app checks before flashing, so the runtime check
    # certified it all the way to the device.
    #
    # Devices dropped from a release must be cleared as well: a leftover
    # .kfpkg for one of them is picked up by both create-spec.py's glob and
    # the hash table below.
    rm -f "${PACKING_DIR}"/*.kfpkg "${PACKING_DIR}/${MANIFEST_NAME}"

    local extracted=0
    for device in "${VALID_DEVICES[@]}"; do
        local zip_entry="krux-${FIRMWARE_VERSION}/maixpy_${device}/kboot.kfpkg"
        local dest_path="${PACKING_DIR}/${device}.kfpkg"

        # Check if entry exists inside the zip
        if ! _zip_has_entry "${zip_path}" "${zip_entry}"; then
            warn "no kboot.kfpkg for '${device}' in this release — skipped"
            continue
        fi

        _zip_extract_entry "${zip_path}" "${zip_entry}" "${dest_path}" \
            || die "Failed to extract ${zip_entry}"
        info "extracted ${device}.kfpkg -> ${dest_path}"
        extracted=$((extracted + 1))
    done

    [[ "${extracted}" -gt 0 ]] || die "no kboot.kfpkg could be extracted from ${zip_path}"

    _kfpkg_hashes
}

_kfpkg_hashes() {
    if ! command -v sha256sum &>/dev/null && ! command -v shasum &>/dev/null; then
        _missing_tool "sha256sum/shasum" "kfpkg SHA256 report"
        return
    fi

    # Hashes are captured after SHA256SUMS's ECDSA signature has been verified
    # against the committed public key and the zip has matched its entry in
    # that SHA256SUMS, from a packing directory that
    # _extract_kfpkg emptied and repopulated from that same zip, so every value
    # below descends from a release proven authentic at build time. Both halves
    # matter: verifying the zip says nothing about a file that was never
    # written from it. They are written to two places:
    #
    #   1. SHA256SUMS next to the .kfpkg files — plain `sha256sum -c` input,
    #      for auditing the source tree by hand:
    #        cd src/utils/firmware/<version> && sha256sum -c SHA256SUMS
    #      This file is NOT embedded into the bundle and is NOT trusted at
    #      runtime.
    #
    #   2. src/utils/firmware_hashes.py — the reference the app actually
    #      checks against before flashing. It has to be Python source rather
    #      than a data file: we build --onefile on all three platforms, so
    #      pure-Python modules stay in the PYZ archive inside the executable
    #      and are imported from there, while --add-data files are unpacked
    #      to a temporary directory. A data-file manifest would sit in that
    #      same writable temp dir as the .kfpkg files it vouches for, and
    #      anything able to rewrite one could rewrite the other.
    local manifest="${PACKING_DIR}/${MANIFEST_NAME}"
    local module="${ROOT_DIR}/${HASHES_MODULE}"

    # Neither is written when a verification step was skipped. The digests are
    # still printed, so firmware fetched with --allow-unverified can be checked
    # by hand and used locally, but without the module create-spec.py refuses to
    # build: a zip nobody verified must not become a distributable binary whose
    # flash screen reports the firmware as matching its build-time hash. Any
    # module left by an earlier run is removed, so this cannot fall back to a
    # stale reference either.
    if [[ "${VERIFICATION_SKIPPED}" -eq 1 ]]; then
        rm -f "${manifest}" "${module}"

        printf '\nDevice: SHA256 of .kfpkg file\n'
        local device dest_path hash
        for device in $(printf '%s\n' "${VALID_DEVICES[@]}" | sort); do
            dest_path="${PACKING_DIR}/${device}.kfpkg"
            [[ -f "${dest_path}" ]] || continue
            hash=$(_sha256_of "${dest_path}")
            printf '%s: %s\n' "${device}" "${hash}"
        done

        warn "verification was skipped — ${HASHES_MODULE} not written"
        warn "this firmware can be used locally, but no build can be made from it"
        return
    fi

    : > "${manifest}"

    cat > "${module}" <<EOF
# Generated by prebuild/fetch_firmware.sh — do not edit by hand.
#
# SHA256 of every embedded <device>.kfpkg, captured after the release's
# SHA256SUMS was verified against selfcustody's public key and the zip matched
# its entry in it.
#
# This lives in Python source on purpose. With --onefile, pure-Python modules
# stay in the PYZ archive embedded in the executable and are never unpacked to
# the runtime temp directory, so these values cannot be rewritten by whatever
# could rewrite the extracted .kfpkg files.
"""firmware_hashes.py"""

FIRMWARE_VERSION = "${FIRMWARE_VERSION}"

FIRMWARE_SHA256 = {
EOF

    printf '\nDevice: SHA256 of .kfpkg file\n'
    local device dest_path hash
    for device in $(printf '%s\n' "${VALID_DEVICES[@]}" | sort); do
        dest_path="${PACKING_DIR}/${device}.kfpkg"
        [[ -f "${dest_path}" ]] || continue
        hash=$(_sha256_of "${dest_path}")
        printf '%s: %s\n' "${device}" "${hash}"
        printf '%s  %s.kfpkg\n' "${hash}" "${device}" >> "${manifest}"
        printf '    "%s.kfpkg": "%s",\n' "${device}" "${hash}" >> "${module}"
    done

    printf '}\n' >> "${module}"

    info "wrote ${manifest}"
    info "wrote ${module}"
}

_write_gitkeep() {
    local gitkeep="${ROOT_DIR}/src/utils/firmware/.gitkeep"
    if [[ ! -f "${gitkeep}" ]]; then
        touch "${gitkeep}"
    fi
}

# ── Main ──────────────────────────────────────────────────────────────────────

main() {
    local arg
    for arg in "$@"; do
        case "${arg}" in
            --allow-unverified) ALLOW_UNVERIFIED=1 ;;
            *) die "Unknown option: ${arg}
Usage: bash prebuild/fetch_firmware.sh [--allow-unverified]" ;;
        esac
    done

    printf '=== Krux Firmware Fetcher — %s ===\n' "${FIRMWARE_VERSION}"

    _require_cmd curl
    _require_unzip_or_python

    if [[ "${ALLOW_UNVERIFIED}" -eq 1 ]]; then
        warn "--allow-unverified: missing verification tools will be skipped, not fatal. But remember what happened."
        warn "a run that skips a check cannot produce a build — see _kfpkg_hashes"
    fi

    mkdir -p "${LANDING_DIR}"

    local zip_path="${LANDING_DIR}/${ZIP_NAME}"
    local sha256_path="${LANDING_DIR}/${SHA256_NAME}"
    local sig_path="${LANDING_DIR}/${SIG_NAME}"

    [[ -f "${PINNED_PEM}" ]] \
        || die "Public key not found at ${PINNED_PEM}.
It is committed to this repository and must not be fetched at build time."

    step "step 1 — downloading assets"
    _download "${BASE_URL}/${ZIP_NAME}"    "${zip_path}"
    _download "${BASE_URL}/${SHA256_NAME}" "${sha256_path}"
    _download "${BASE_URL}/${SIG_NAME}"    "${sig_path}"
    info "using committed public key ${PINNED_PEM}"

    # The signature covers SHA256SUMS, not the zip, so it is checked first:
    # nothing is read out of SHA256SUMS before it is known to be authentic.
    step "step 2 — verifying integrity"
    _verify_signature "${sha256_path}" "${sig_path}" "${PINNED_PEM}"
    _verify_sha256    "${zip_path}" "${sha256_path}"

    step "step 3 — extracting firmware"
    _extract_kfpkg "${zip_path}"

    _write_gitkeep

    printf '\n=== Done! ===\n'
    printf 'Firmware binaries are at:\n'
    printf '  %s/\n' "${PACKING_DIR}"
    printf '\nLanding files (zip + signatures) are at:\n'
    printf '  %s/\n' "${LANDING_DIR}"
    printf '\nYou can safely delete the landing folder after building:\n'
    printf '  rm -rf %s\n' "${LANDING_DIR}"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
