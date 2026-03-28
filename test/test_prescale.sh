#!/bin/bash
# Test script for CLOCK_PRESCALE_SHIFT changes
# Validates both backwards-compatibility (SHIFT=0) and high-freq MCU (SHIFT>0)
#
# Usage: ./test/test_prescale.sh [--verbose]
#
# Cross-compiler requirements:
#   - simulator / linux targets: system gcc (always available)
#   - stm32 targets:  arm-none-eabi-gcc
#   - avr targets:    avr-gcc

set -e
cd "$(dirname "$0")/.."

VERBOSE=0
[ "$1" = "--verbose" ] && VERBOSE=1

PASS=0
FAIL=0
ERRORS=()

ok()   { echo "  [PASS] $*"; PASS=$((PASS+1)); }
fail() { echo "  [FAIL] $*"; FAIL=$((FAIL+1)); ERRORS+=("$*"); }

# Build with a base config file.
# Extra arguments are KEY=VALUE pairs; they are injected before olddefconfig.
# CLOCK_FREQ needs LOW_LEVEL_OPTIONS=y to be user-settable (otherwise Kconfig
# always resets it to the platform default).
try_build() {
    local config_file="$1"
    shift

    cp "$config_file" .config

    # Inject all overrides (including LOW_LEVEL_OPTIONS so CLOCK_FREQ is editable)
    for kv in "$@"; do
        key="${kv%%=*}"
        grep -v "^${key}=" .config > .config.tmp && mv .config.tmp .config || true
        echo "$kv" >> .config
    done
    # Enable LOW_LEVEL_OPTIONS so CLOCK_FREQ prompt is visible to Kconfig
    grep -q "^CONFIG_LOW_LEVEL_OPTIONS=" .config || echo "CONFIG_LOW_LEVEL_OPTIONS=y" >> .config

    if [ $VERBOSE -eq 1 ]; then
        make olddefconfig
        make
    else
        make olddefconfig > /dev/null 2>&1
        local log
        log=$(make 2>&1) || { echo "$log" | tail -20; return 1; }
    fi
}

# Read CLOCK_FREQ from the compiled klipper.dict
dict_clock_freq() {
    python3 -c "
import json, sys
try:
    with open('out/klipper.dict') as f:
        d = json.load(f)
    print(d['config']['CLOCK_FREQ'])
except Exception as e:
    print('ERROR:', e, file=sys.stderr)
    sys.exit(1)
"
}

# Build + verify CLOCK_FREQ in the output dict
build_and_check() {
    local label="$1"
    local expected_freq="$2"
    local config_file="$3"
    shift 3

    if try_build "$config_file" "$@"; then
        ok "$label — build"
        local got
        got=$(dict_clock_freq 2>/dev/null) || got="ERROR"
        if [ "$got" = "$expected_freq" ]; then
            ok "$label — CLOCK_FREQ=${expected_freq} in dict"
        else
            fail "$label — expected CLOCK_FREQ=${expected_freq}, got: ${got}"
        fi
    else
        fail "$label — build failed"
        fail "$label — CLOCK_FREQ check skipped"
    fi
}

# Skip block if cross-compiler is missing
need_tool() {
    local tool="$1"
    if ! command -v "$tool" > /dev/null 2>&1; then
        echo "  [SKIP] $tool not found"
        return 1
    fi
    return 0
}

echo "========================================"
echo " CLOCK_PRESCALE_SHIFT Build Test Suite"
echo "========================================"

# ── 1. Simulator: SHIFT=0 (backwards compat) ─────────────────────────────────
echo
echo "Test 1: Simulator — SHIFT=0 (backward compat)"
build_and_check \
    "simulator SHIFT=0" "20000000" \
    test/configs/hostsimulator.config \
    "CONFIG_CLOCK_PRESCALE_SHIFT=0"

# ── 2. Simulator: SHIFT=1, CLOCK_FREQ=600 MHz → logical 300 MHz ──────────────
echo
echo "Test 2: Simulator — SHIFT=1, CLOCK_FREQ=600 MHz → logical 300 MHz"
build_and_check \
    "simulator SHIFT=1 600MHz" "300000000" \
    test/configs/hostsimulator.config \
    "CONFIG_CLOCK_FREQ=600000000" \
    "CONFIG_CLOCK_PRESCALE_SHIFT=1"

# ── 3. Simulator: SHIFT=2, CLOCK_FREQ=1 GHz → logical 250 MHz ───────────────
echo
echo "Test 3: Simulator — SHIFT=2, CLOCK_FREQ=1 GHz → logical 250 MHz"
build_and_check \
    "simulator SHIFT=2 1GHz" "250000000" \
    test/configs/hostsimulator.config \
    "CONFIG_CLOCK_FREQ=1000000000" \
    "CONFIG_CLOCK_PRESCALE_SHIFT=2"

# ── 4. Linux process: SHIFT=0 ────────────────────────────────────────────────
echo
echo "Test 4: Linux process — SHIFT=0 (backward compat)"
build_and_check \
    "linux SHIFT=0" "50000000" \
    test/configs/linuxprocess.config \
    "CONFIG_CLOCK_PRESCALE_SHIFT=0"

# ── 5. Linux process: SHIFT=1, CLOCK_FREQ=600 MHz → logical 300 MHz ──────────
echo
echo "Test 5: Linux process — SHIFT=1, CLOCK_FREQ=600 MHz → logical 300 MHz"
build_and_check \
    "linux SHIFT=1 600MHz" "300000000" \
    test/configs/linuxprocess.config \
    "CONFIG_CLOCK_FREQ=600000000" \
    "CONFIG_CLOCK_PRESCALE_SHIFT=1"

# ── 6. STM32H743 (armcm_timer.c path) — needs arm-none-eabi-gcc ─────────────
echo
echo "Test 6: STM32H743 — SHIFT=0 (armcm_timer.c path)"
if need_tool arm-none-eabi-gcc; then
    build_and_check \
        "stm32h743 SHIFT=0" "480000000" \
        test/configs/stm32h743.config \
        "CONFIG_CLOCK_PRESCALE_SHIFT=0"
fi

# ── 7. AVR ATmega2560 (avr/timer.c path) — needs avr-gcc ────────────────────
echo
echo "Test 7: AVR ATmega2560 — SHIFT=0 (avr/timer.c path)"
if need_tool avr-gcc; then
    build_and_check \
        "avr atmega2560 SHIFT=0" "16000000" \
        test/configs/atmega2560.config \
        "CONFIG_CLOCK_PRESCALE_SHIFT=0"
fi

# ── 8. RISC-V cross-compile: linux process SHIFT=1, 600 MHz ──────────────────
# Uses riscv64-linux-gnu-gcc (with glibc) for MACH_LINUX.
# riscv64-unknown-elf-gcc is bare-metal and lacks the Linux system headers.
# A clean is required so the RISC-V compiler actually builds the ELF rather
# than reusing the host-gcc artifacts from a previous test.
echo
echo "Test 8: Linux process — RISC-V cross-compile (riscv64-linux-gnu), SHIFT=1, 600 MHz"
if need_tool riscv64-linux-gnu-gcc; then
    label="riscv linux-gnu cross-compile SHIFT=1 600MHz"
    try_build \
        test/configs/linuxprocess.config \
        "CONFIG_CLOCK_FREQ=600000000" \
        "CONFIG_CLOCK_PRESCALE_SHIFT=1"
    make clean > /dev/null 2>&1
    if log=$(make CROSS_PREFIX=riscv64-linux-gnu- 2>&1); then
        ok "$label — build"
        got=$(dict_clock_freq 2>/dev/null) || got="ERROR"
        if [ "$got" = "300000000" ]; then
            ok "$label — CLOCK_FREQ=300000000 in dict"
        else
            fail "$label — expected 300000000, got: ${got}"
        fi
        arch=$(file out/klipper.elf 2>/dev/null | grep -o "RISC-V" || echo "not RISC-V")
        if [ "$arch" = "RISC-V" ]; then
            ok "$label — ELF is RISC-V"
        else
            fail "$label — ELF architecture check failed (got: $(file out/klipper.elf 2>/dev/null | cut -d, -f2))"
        fi
    else
        echo "$log" | tail -20
        fail "$label — build failed"
    fi
fi

# ── 9. Arithmetic sanity ──────────────────────────────────────────────────────
echo
echo "Test 9: Arithmetic sanity (MAX_NOMINAL_DURATION=2.0 vs old 3.0)"
if python3 - <<'PYEOF'
import sys

MAX_TICKS = (1 << 31) - 1
all_ok = True

# (label, hw_freq, shift, max_dur, expect_safe)
cases = [
    # Current platforms — always safe
    ("STM32H7 400 MHz SHIFT=0 dur=2s",   400_000_000, 0, 2.0, True),
    # High-freq, new MAX_DUR=2s, no prescale — still safe
    ("600 MHz SHIFT=0 dur=2s",            600_000_000, 0, 2.0, True),
    # High-freq, new MAX_DUR=2s, prescale — safe
    ("600 MHz SHIFT=1 dur=2s",            600_000_000, 1, 2.0, True),
    ("1 GHz   SHIFT=1 dur=2s",          1_000_000_000, 1, 2.0, True),
    ("1.5 GHz SHIFT=2 dur=2s",          1_500_000_000, 2, 2.0, True),
    # OLD MAX_DUR=3s would overflow at 720 MHz without prescale
    ("720 MHz SHIFT=0 OLD dur=3s → overflow", 720_000_000, 0, 3.0, False),
    # NEW MAX_DUR=2s keeps 720 MHz safe without prescale
    ("720 MHz SHIFT=0 NEW dur=2s → safe",     720_000_000, 0, 2.0, True),
]

for label, hw_freq, shift, dur, expect_safe in cases:
    logical = hw_freq >> shift
    ticks = logical * dur
    safe = ticks < MAX_TICKS
    correct = safe == expect_safe
    status = "PASS" if correct else "FAIL"
    print(f"  [{status}] {label}: {ticks/1e9:.3f}B {'<' if safe else '≥'} {MAX_TICKS/1e9:.3f}B")
    if not correct:
        all_ok = False

sys.exit(0 if all_ok else 1)
PYEOF
then
    PASS=$((PASS+1))
else
    FAIL=$((FAIL+1))
    ERRORS+=("Arithmetic sanity check")
fi

# ── Summary ───────────────────────────────────────────────────────────────────
echo
echo "========================================"
printf " Results: %d passed, %d failed\n" $PASS $FAIL
echo "========================================"
if [ ${FAIL} -gt 0 ]; then
    echo "Failed:"
    for e in "${ERRORS[@]}"; do echo "  - $e"; done
    rm -f .config
    exit 1
fi
echo "All tests passed."
rm -f .config
