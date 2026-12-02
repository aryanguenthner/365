#!/usr/bin/env bash
# AI Hardware Assessment
# Reports system, CPU, memory, GPU (and which GPU is actually in use), storage.
# Read-only: installs nothing.

set -u

SUDO=""
[ "$(id -u)" -ne 0 ] && SUDO="sudo"

have()    { command -v "$1" >/dev/null 2>&1; }
section() { printf '\n===== %s =====\n' "$1"; }

vendor_name() {
    case "$1" in
        0x8086) echo "Intel" ;;
        0x10de) echo "NVIDIA" ;;
        0x1002) echo "AMD/Radeon" ;;
        0x15ad) echo "VMware (virtual)" ;;
        0x80ee) echo "VirtualBox (virtual)" ;;
        0x1af4) echo "virtio (virtual)" ;;
        0x1234) echo "QEMU/Bochs (virtual)" ;;
        *)      echo "Unknown ($1)" ;;
    esac
}

# List PCI slots of display-class devices (class 0x03xxxx) straight from sysfs,
# so it works with or without pciutils.
gpu_slot_list() {
    local d
    for d in /sys/bus/pci/devices/*; do
        [ -e "$d/class" ] || continue
        case "$(cat "$d/class")" in
            0x03*) basename "$d" ;;
        esac
    done
}

# ---------------------------------------------------------------- SYSTEM
section "SYSTEM"
virt=$(systemd-detect-virt 2>/dev/null || true)
[ -z "$virt" ] && virt="none"
if [ "$virt" = "none" ]; then
    echo "Type:    bare metal"
else
    echo "Type:    virtual machine ($virt)"
fi
if have dmidecode; then
    echo "Vendor:  $($SUDO dmidecode -s system-manufacturer 2>/dev/null)"
    echo "Product: $($SUDO dmidecode -s system-product-name 2>/dev/null)"
    echo "Version: $($SUDO dmidecode -s system-version 2>/dev/null)"
else
    echo "dmidecode not installed (apt install dmidecode)"
fi
echo "Kernel:  $(uname -r)"

# ---------------------------------------------------------------- CPU
section "CPU"
lscpu | grep -E '^(Model name|CPU\(s\)|Thread\(s\) per core|Core\(s\) per socket|Socket\(s\)|CPU max MHz)'

# ---------------------------------------------------------------- MEMORY
section "MEMORY"
free -h

# ---------------------------------------------------------------- GPU (hardware)
section "GPU HARDWARE"
if ! have lspci; then
    echo "(lspci not installed: apt install pciutils; falling back to sysfs)"
fi
gpu_slots=$(gpu_slot_list)
if [ -z "$gpu_slots" ]; then
    echo "No GPU found on the PCI bus."
else
    for slot in $gpu_slots; do
        dev="/sys/bus/pci/devices/$slot"
        vid=$(cat "$dev/vendor" 2>/dev/null)
        drv="none"
        [ -e "$dev/driver" ] && drv=$(basename "$(readlink -f "$dev/driver")")
        boot="no"
        [ "$(cat "$dev/boot_vga" 2>/dev/null)" = "1" ] && boot="yes"

        if have lspci; then
            echo "[$slot] $(lspci -s "$slot" | cut -d' ' -f2-)"
        else
            echo "[$slot] vendor=$vid device=$(cat "$dev/device" 2>/dev/null)"
        fi
        echo "    Vendor:         $(vendor_name "$vid")"
        echo "    Kernel driver:  $drv"
        echo "    Boot/primary:   $boot"
        if have lspci; then
            modules=$(lspci -nnk -s "$slot" | awk -F': ' '/Kernel modules/{print $2}')
            [ -n "$modules" ] && echo "    Modules:        $modules"
        fi

        # Which DRM card + connected displays belong to this device
        for card in /sys/class/drm/card[0-9]*; do
            [ -e "$card/device" ] || continue
            [ "$(basename "$(readlink -f "$card/device")")" = "$slot" ] || continue
            cname=$(basename "$card")
            echo "    DRM node:       $cname"
            conns=""
            for c in /sys/class/drm/${cname}-*; do
                [ -e "$c/status" ] || continue
                [ "$(cat "$c/status")" = "connected" ] && conns="$conns $(basename "$c" | sed "s/^${cname}-//")"
            done
            echo "    Displays:      ${conns:- none connected}"
        done
    done
fi

# ---------------------------------------------------------------- GPU (in use)
section "GPU IN USE"

# 1) Renderer the desktop session is actually using (OpenGL)
if ! have glxinfo; then
    echo "OpenGL renderer: glxinfo not installed (apt install mesa-utils)"
elif [ -z "${DISPLAY:-}" ]; then
    echo "OpenGL renderer: DISPLAY not set (as root try: DISPLAY=:0 $0, or run without sudo/su)"
else
    echo "Default OpenGL renderer: $(glxinfo -B 2>/dev/null | awk -F': ' '/OpenGL renderer string/{print $2}')"
    off=$(DRI_PRIME=1 glxinfo -B 2>/dev/null | awk -F': ' '/OpenGL renderer string/{print $2}')
    [ -n "$off" ] && echo "PRIME offload renderer:  $off"
fi

# 2) NVIDIA
if have nvidia-smi; then
    echo
    echo "-- NVIDIA --"
    nvidia-smi --query-gpu=name,driver_version,utilization.gpu,memory.used,memory.total \
               --format=csv,noheader 2>/dev/null
    nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv,noheader 2>/dev/null \
        | sed 's/^/  proc: /'
fi

# 3) AMD
for busy in /sys/class/drm/card*/device/gpu_busy_percent; do
    [ -e "$busy" ] || continue
    card=$(echo "$busy" | cut -d/ -f5)
    echo
    echo "-- AMD ($card) --"
    echo "GPU busy: $(cat "$busy")%"
    break
done
have rocm-smi && rocm-smi --showuse --showmemuse 2>/dev/null | grep -E 'GPU|%' | head -n 6

# 4) Intel
has_intel_gpu=0
for s in $(gpu_slot_list); do
    [ "$(cat "/sys/bus/pci/devices/$s/vendor" 2>/dev/null)" = "0x8086" ] && has_intel_gpu=1
done
if [ "$has_intel_gpu" = "1" ]; then
    echo
    echo "-- Intel --"
    if have intel_gpu_top && [ "$virt" = "none" ]; then
        # one 1-second JSON sample; engine busy % shows live usage
        $SUDO timeout 3 intel_gpu_top -J -s 1000 -n 1 2>/dev/null \
            | grep -E '"(Render/3D|Video|VideoEnhance|Blitter)"|busy' | head -n 8
    elif [ "$virt" != "none" ]; then
        echo "Running in a VM: no Intel GPU passthrough, intel_gpu_top not applicable."
    else
        echo "intel_gpu_top not installed (apt install intel-gpu-tools)"
    fi
fi

# 5) Compute APIs (relevant for AI workloads)
echo
echo "-- Compute / Vulkan --"
if have vulkaninfo; then
    vulkaninfo --summary 2>/dev/null | grep -E 'deviceName|driverName' | sed 's/^ */  /'
else
    echo "  vulkaninfo not installed (apt install vulkan-tools)"
fi
if have clinfo; then
    clinfo -l 2>/dev/null | sed 's/^/  OpenCL: /'
else
    echo "  clinfo not installed (apt install clinfo)"
fi

# ---------------------------------------------------------------- STORAGE
section "STORAGE"
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT,MODEL

# ---------------------------------------------------------------- OLLAMA (optional)
if have ollama; then
    section "OLLAMA"
    echo "Client: $(ollama --version 2>&1 | awk '/client version/{print $NF}')"
    if models=$(ollama list 2>/dev/null); then
        echo "$models"
    else
        echo "Server not running (start with: ollama serve)"
    fi
fi
