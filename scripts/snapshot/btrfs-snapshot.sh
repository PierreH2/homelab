#!/bin/bash
#
# btrfs-snapshot.sh - Snapper management for a Btrfs root filesystem
#
# Uses snapper to create and manage Btrfs snapshots of the root filesystem.
# Allows rollback to a previous state after risky changes (kernel updates,
# system config changes, crash fix experiments, etc.)
#
# Ubuntu 26.04: install snapper (universe) and btrfs-progs, then configure
# snapper "root" for the root subvolume before using this script.
# Created snapshots use snapper's "number" cleanup policy.
# Rollback requires a boot configuration that uses the default Btrfs subvolume;
# verify GRUB, initramfs and /etc/fstab before relying on it.
# Snapshots exclude separate mounts and nested subvolumes and are not backups.
#
# Usage:
#   btrfs-snapshot.sh list
#   btrfs-snapshot.sh create [description]
#   btrfs-snapshot.sh rollback <id>
#   btrfs-snapshot.sh delete <id>
#   btrfs-snapshot.sh diff <id1> <id2>
#   btrfs-snapshot.sh status
#

set -euo pipefail

SNAPPER=(snapper -c root)

usage() {
    cat <<EOF
Usage: $(basename "$0") <command> [args]

Commands:
  list                  List all snapshots with IDs and descriptions
  create [description]  Create a new snapshot of current root state
  rollback <id>         Roll back to snapshot #id (reboot required to apply)
  delete <id>           Delete a snapshot
  diff <id1> <id2>      Show content differences between two snapshots
  status                Show snapper config and disk usage

Examples:
  $(basename "$0") create 'before-amd-pmc-blacklist'
  $(basename "$0") list
  $(basename "$0") rollback 3
  $(basename "$0") diff 2 4
  $(basename "$0") delete 1

Tip: Always create a snapshot before making system changes:
  sudo $(basename "$0") create "pre-<change-description>"
EOF
}

require_root() {
    if [ "$EUID" -ne 0 ]; then
        echo "Error: This command requires root. Run with sudo." >&2
        exit 1
    fi
}

require_id() {
    if [[ ! ${1:-} =~ ^[0-9]+$ ]]; then
        echo "Error: a numeric snapshot ID is required." >&2
        exit 1
    fi
}

cmd="${1:-}"

case "$cmd" in
    list)
        sudo "${SNAPPER[@]}" list
        ;;

    create)
        require_root "$@"
        DESC="${2:-manual-$(date +%Y%m%d_%H%M)}"
        "${SNAPPER[@]}" create --description "$DESC" --cleanup-algorithm number
        echo ""
        echo "✓ Snapshot created: '$DESC'"
        echo ""
        "${SNAPPER[@]}" list
        ;;

    rollback)
        require_root "$@"
        ID="${2:-}"
        require_id "$ID"

        if [[ $(< /proc/cmdline) =~ (^|[[:space:]])rootflags=[^[:space:]]*subvol(id)?= ]]; then
            echo "Error: kernel rootflags explicitly selects a Btrfs subvolume; rollback would not select it at boot." >&2
            exit 1
        fi
        if ! fstab_options=$(findmnt --fstab --mountpoint / --noheadings --output OPTIONS); then
            echo "Error: could not find or read the root entry in /etc/fstab; verify the boot configuration before rollback." >&2
            exit 1
        fi
        case ",${fstab_options//$'\n'/,}," in
            *,subvol=*|*,subvolid=*)
                echo "Error: /etc/fstab explicitly selects a root subvolume; review the boot configuration before rollback." >&2
                exit 1
                ;;
        esac

        echo "=============================================="
        echo "  Rolling back to snapshot #$ID"
        echo "=============================================="
        echo ""
        "${SNAPPER[@]}" list
        echo ""
        echo "This sets the Btrfs default subvolume to a writable copy of snapshot #$ID."
        echo "The current root is preserved as a snapshot. A reboot is required."
        echo "Verify GRUB and initramfs boot from the default subvolume first."
        echo "Separate mounts and nested subvolumes are not rolled back."
        echo ""
        if ! read -p "Continue? [y/N] " -n 1 -r; then
            echo "Error: could not read confirmation." >&2
            exit 1
        fi
        echo ""
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            echo "Cancelled."
            exit 0
        fi

        "${SNAPPER[@]}" rollback "$ID"
        echo ""
        echo "✓ Rollback prepared to snapshot #$ID."
        echo "  Reboot to apply, then verify the active root subvolume:"
        echo "    sudo reboot"
        echo ""
        echo "  After reboot, verify state with:"
        echo "    sudo snapper -c root list"
        echo "    sudo btrfs subvolume show /"
        ;;

    delete)
        require_root "$@"
        ID="${2:-}"
        require_id "$ID"
        "${SNAPPER[@]}" delete "$ID"
        echo "✓ Snapshot #$ID deleted."
        echo ""
        "${SNAPPER[@]}" list
        ;;

    diff)
        ID1="${2:-}"
        ID2="${3:-}"
        require_id "$ID1"
        require_id "$ID2"
        sudo "${SNAPPER[@]}" diff "${ID1}..${ID2}"
        ;;

    status)
        echo "=== Snapper config ==="
        sudo "${SNAPPER[@]}" get-config
        echo ""
        echo "=== Snapshots ==="
        sudo "${SNAPPER[@]}" list
        echo ""
        echo "=== Btrfs disk usage ==="
        sudo btrfs filesystem usage /
        echo ""
        echo "=== Subvolumes ==="
        sudo btrfs subvolume list /
        ;;

    ""|help|--help|-h)
        usage
        ;;

    *)
        echo "Unknown command: $cmd"
        echo ""
        usage
        exit 1
        ;;
esac
