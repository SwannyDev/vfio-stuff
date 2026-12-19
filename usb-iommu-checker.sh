#!/usr/bin/env bash
# List connected USB devices and whether their PCI USB controller has
# an isolated IOMMU group. Does not change system settings.

shopt -s nullglob

pci_root=/sys/bus/pci/devices
usb_root=/sys/bus/usb/devices

declare -A controller_group
declare -A controller_isolated

# Record IOMMU group and isolation status for every PCI USB controller.
for pci in "$pci_root"/*; do
    [[ -r "$pci/class" ]] || continue
    class=$(<"$pci/class")
    [[ "$class" == 0x0c03* ]] || continue

    bdf=${pci##*/}
    group_link="$pci/iommu_group"

    if [[ ! -e "$group_link" ]]; then
        controller_group["$bdf"]="-"
        controller_isolated["$bdf"]="NO (no IOMMU group)"
        continue
    fi

    group_dir=$(readlink -f -- "$group_link")
    group=${group_dir##*/}
    controller_group["$bdf"]=$group

    controller_path=$(readlink -f -- "$pci")
    isolated=1
    usb_controller_count=0

    for member in "$group_dir"/devices/*; do
        [[ -e "$member" ]] || continue

        member_bdf=${member##*/}
        member_path=$(readlink -f -- "$member")
        member_class=""

        [[ -r "$member/class" ]] && member_class=$(<"$member/class")

        if [[ "$member_class" == 0x0c03* ]]; then
            ((usb_controller_count += 1))
            # A second USB controller in the same group means it is not isolated.
            [[ "$member_bdf" == "$bdf" ]] || isolated=0
        elif [[ "$member_class" == 0x0604* &&
                "$controller_path" == "$member_path/"* ]]; then
            # Allow only PCI bridges that are ancestors of this controller.
            :
        else
            # Any other group member makes the controller non-isolated.
            isolated=0
        fi
    done

    ((usb_controller_count == 1)) || isolated=0

    if ((isolated)); then
        controller_isolated["$bdf"]="YES"
    else
        controller_isolated["$bdf"]="NO"
    fi
done

# Walk up a USB device's sysfs path to find its PCI USB controller.
find_usb_controller() {
    local path=$1
    local class

    while [[ "$path" == /sys/* ]]; do
        if [[ -r "$path/class" ]]; then
            class=$(<"$path/class")
            if [[ "$class" == 0x0c03* ]]; then
                basename -- "$path"
                return 0
            fi
        fi

        [[ "$path" == "/" ]] && break
        path=${path%/*}
        [[ -n "$path" ]] || path="/"
    done

    return 1
}

clean_field() {
    tr '\t\r\n' '   ' <<<"$1"
}

headers=("USB device" "VID:PID" "Description" "Controller" "IOMMU group" "Isolated?")
declare -a col1 col2 col3 col4 col5 col6

widths=()
for i in "${!headers[@]}"; do
    widths[i]=${#headers[i]}
done

for usb in "$usb_root"/*; do
    name=${usb##*/}

    # USB root hubs are virtual hubs; skip them.
    [[ "$name" == usb[0-9]* ]] && continue

    # USB interfaces lack idVendor/idProduct; skip them.
    [[ -r "$usb/idVendor" && -r "$usb/idProduct" ]] || continue

    usb_path=$(readlink -f -- "$usb")
    vid=$(<"$usb/idVendor")
    pid=$(<"$usb/idProduct")
    manufacturer=""
    product=""

    [[ -r "$usb/manufacturer" ]] && manufacturer=$(<"$usb/manufacturer")
    [[ -r "$usb/product" ]] && product=$(<"$usb/product")

    description=$(clean_field "${manufacturer:+$manufacturer }$product")

    if controller=$(find_usb_controller "$usb_path"); then
        group=${controller_group[$controller]:-"-"}
        isolated=${controller_isolated[$controller]:-"NO (no IOMMU group)"}
    else
        controller="-"
        group="-"
        isolated="NO (no PCI USB controller found)"
    fi

    col1+=("$name")
    col2+=("$vid:$pid")
    col3+=("$description")
    col4+=("$controller")
    col5+=("$group")
    col6+=("$isolated")

    values=("$name" "$vid:$pid" "$description" "$controller" "$group" "$isolated")
    for i in "${!values[@]}"; do
        ((${#values[i]} > widths[i])) && widths[i]=${#values[i]}
    done
done

if ((${#col1[@]} == 0)); then
    printf 'No connected USB devices found.\n'
else
    printf '%-*s  %-*s  %-*s  %-*s  %-*s  %s\n' \
        "${widths[0]}" "${headers[0]}" \
        "${widths[1]}" "${headers[1]}" \
        "${widths[2]}" "${headers[2]}" \
        "${widths[3]}" "${headers[3]}" \
        "${widths[4]}" "${headers[4]}" \
        "${headers[5]}"

    for i in "${!col1[@]}"; do
        printf '%-*s  %-*s  %-*s  %-*s  %-*s  %s\n' \
            "${widths[0]}" "${col1[i]}" \
            "${widths[1]}" "${col2[i]}" \
            "${widths[2]}" "${col3[i]}" \
            "${widths[3]}" "${col4[i]}" \
            "${widths[4]}" "${col5[i]}" \
            "${col6[i]}"
    done
fi
