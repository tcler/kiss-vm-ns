#!/usr/bin/env bash
# yin-jianhong@163.com
#
# read/show static PE classification of windows PE(exe) file 
# Output matches the tag the tool prints after "#":
#   #PE32+,x64,managed                  compiled for x64
#   #PE32,x86,managed,32bit-only        /platform:x86  (CorFlags 32BITREQ)
#   #PE32,x86,managed,anycpu,pref32     AnyCPU + Prefer32Bit (CorFlags 32BITPREF)
#   #PE32,x86,managed,anycpu,host       AnyCPU, follows the host process bitness
#   #PE32,x86,native                    no CLI header (not a .NET image)

Usage() { echo "Usage: $0 your-pefile.exe"; }
u16() { od -An -tu2 -j "$1" -N2 "$f" 2>/dev/null | tr -d ' \n'; }
u32() { od -An -tu4 -j "$1" -N4 "$f" 2>/dev/null | tr -d ' \n'; }

f=${1:-}
if [ -z "$f" ] || [ ! -f "$f" ]; then
	Usage >&2
	exit 2
fi

echo -en "$f\t"

pe=$(u32 60)
[ -n "$pe" ] || { echo "{warn} not a PE file: $f" >&2; exit 1; }

machine=$(u16 $((pe + 4)))
nsec=$(u16 $((pe + 6)))
optsz=$(u16 $((pe + 20)))
magic=$(u16 $((pe + 24)))

case $magic in
267)	kind=PE32;;    # 0x10B
523)	kind=PE32+;;   # 0x20B
*)	echo "{warn} not a PE32 image: $f" >&2; exit 1;;
esac

case $machine in
332)	arch=x86;;   # 0x014C i386
34404)	arch=x64;;   # 0x8664 x86_64
43620)	arch=arm64;; # 0xAA64
*)	arch=$(printf '0x%04X' "$machine") ;;
esac

# CLI header is data directory 14; the directory array starts after the fixed optional header.
if [ "$kind" = PE32 ]; then
	ddir=$((pe + 24 + 96))
else
	ddir=$((pe + 24 + 112))
fi
cli=$(u32 $((ddir + 14 * 8)))

# No CLI header -> native image.
if [ "${cli:-0}" -eq 0 ]; then
	echo "#$kind,$arch,native"
	exit 0
fi

# Map the CLI header RVA to a file offset through the section table.
sect=$((pe + 24 + optsz))
cor=0
found=0
for ((i = 0; i < nsec; i++)); do
	s=$((sect + i * 40))
	vsz=$(u32 $((s + 8)))
	va=$(u32 $((s + 12)))
	rsz=$(u32 $((s + 16)))
	rp=$(u32 $((s + 20)))
	span=$vsz
	[ "$rsz" -gt "$span" ] && span=$rsz

	if [ "$cli" -ge "$va" ] && [ "$cli" -lt $((va + span)) ]; then
		cor=$(u32 $((rp + cli - va + 16)))
		found=1
		break
	fi
done

if [ "$found" -eq 0 ]; then
	echo "#$kind,$arch,managed"   # CLI RVA not mappable; flags unknown
	exit 0
fi

# A PE32+ image is x64-only by construction.
if [ "$kind" = "PE32+" ]; then
	echo "#$kind,$arch,managed"
	exit 0
fi

if [ $((cor & 0x20000)) -ne 0 ]; then        # 32BITPREFERRED
	echo "#$kind,$arch,managed,anycpu,pref32"
elif [ $((cor & 0x2)) -ne 0 ]; then          # 32BITREQUIRED
	echo "#$kind,$arch,managed,32bit-only"
else                                         # ILONLY only
	echo "#$kind,$arch,managed,anycpu,host"
fi
