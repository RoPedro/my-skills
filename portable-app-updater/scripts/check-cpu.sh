#!/bin/sh
# check-cpu.sh: does this CPU support x86-64-v3 (AVX2 level: Ryzen, Intel 4th gen/Haswell
# or newer)? Used ONLY on a first install, to pick between an app's v3 build and its
# legacy fallback. Reads /proc/cpuinfo; runs nothing else.
#
# Prints one line:  CPU {"arch":"x86_64","model":"...","x86_64_v3":true,"missing":""}

arch=$(uname -m)
model=$(grep -m 1 '^model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2- | sed 's/^ *//; s/"/\\"/g')
missing=''

if [ "$arch" = x86_64 ]; then
    flags=" $(grep -m 1 '^flags' /proc/cpuinfo | cut -d: -f2) "
    # x86-64-v3 = AVX, AVX2, BMI1, BMI2, F16C, FMA, LZCNT (shown as "abm"), MOVBE, XSAVE
    for f in avx avx2 bmi1 bmi2 f16c fma abm movbe xsave; do
        case $flags in *" $f "*) ;; *) missing="$missing $f" ;; esac
    done
else
    missing=" not-x86_64"
fi

if [ -z "$missing" ]; then v3=true; else v3=false; fi
printf 'CPU {"arch":"%s","model":"%s","x86_64_v3":%s,"missing":"%s"}\n' "$arch" "$model" "$v3" "${missing# }"
