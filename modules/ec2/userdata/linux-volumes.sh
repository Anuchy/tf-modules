#!/bin/bash

exec > >(tee -a /root/volume-setup.log | logger -t volume-setup -s 2>/dev/console) 2>&1
 
set -u
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

echo "Volume setup started: $(date)"

# ============================================================
#  CLIENT VALUES - sirf ye section edit karo
#  Format: "device|mount path|size GB"
#  Example: "xvdb|/data|100"   "xvdc|SWAP|8"
#  Mount path khali = slot skip
#  device aur size wahi rakho jo Terraform me volume ka hai
# ============================================================
SLOTS=(
  "xvdb|/home|100"
  "xvdc|/var|200"
  "xvdd||0"
  "xvde||0"
  "xvdf||0"
  "xvdg||0"
  "xvdh||0"
  "xvdi||0"
  "xvdj||0"
  "xvdk||0"
  "xvdl||0"
  "xvdm||0"
  "xvdn||0"
  "xvdo||0"
  "xvdp||0"
)
# ====================== EDIT END ============================

DEVICES=()
MOUNT_PATHS=()
VOLUME_SIZES=()
for SLOT in "${SLOTS[@]}"; do
  IFS='|' read -r BDEV MP SZ <<< "$SLOT"
  [ -n "$MP" ] || continue
  DEVICES+=("${BDEV#/dev/}")
  MOUNT_PATHS+=("$MP")
  VOLUME_SIZES+=("$SZ")
done
REQUIRED_VOLUMES=${#MOUNT_PATHS[@]}

# ------------------------------------------------------------
# Package helper (retry, kyunki boot par repo late ready hota hai)
# ------------------------------------------------------------
ensure_cmd() {
  CMD="$1"
  PKG="$2"
  command -v "$CMD" >/dev/null 2>&1 && return 0
  for TRY in 1 2 3 4 5 6; do
    echo "Installing $PKG (try $TRY)"
    if command -v zypper >/dev/null 2>&1; then
      zypper --non-interactive refresh >/dev/null 2>&1 || true
      zypper --non-interactive install "$PKG" || true
    elif command -v apt-get >/dev/null 2>&1; then
      export DEBIAN_FRONTEND=noninteractive
      apt-get update -y || true
      apt-get install -y "$PKG" || true
    elif command -v dnf >/dev/null 2>&1; then
      dnf install -y "$PKG" || true
    elif command -v yum >/dev/null 2>&1; then
      yum install -y "$PKG" || true
    else
      return 1
    fi
    command -v "$CMD" >/dev/null 2>&1 && return 0
    sleep 20
  done
  return 1
}

if [ "$REQUIRED_VOLUMES" -eq 0 ]; then
  echo "No additional volumes configured, nothing to do."
  exit 0
fi

# ------------------------------------------------------------
# Auto retry: jab tak sab volumes set na ho, har boot par ye script dobara chalegi
# (/etc me copy, kyunki /etc kabhi data volume par nahi jata)
# ------------------------------------------------------------
RETRY_SCRIPT=/etc/volume-setup.sh
RETRY_UNIT=volume-setup.service
[ "$(readlink -f "$0")" = "$RETRY_SCRIPT" ] || install -m 700 "$0" "$RETRY_SCRIPT"
cat > "/etc/systemd/system/$RETRY_UNIT" <<UNIT
[Unit]
Description=Data volume setup retry
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/bash $RETRY_SCRIPT

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable "$RETRY_UNIT"

ensure_cmd mkfs.xfs xfsprogs || { echo "ERROR: xfsprogs not available"; exit 1; }
ensure_cmd nvme nvme-cli || echo "WARNING: nvme-cli not available, size based matching will be used"

# ------------------------------------------------------------
# Wait for data disks
# ------------------------------------------------------------
echo "Configured data volumes: $REQUIRED_VOLUMES"

for ATTEMPT in $(seq 1 120); do
  DISK_COUNT=$(lsblk -dn -o NAME,TYPE -e 7,11 | awk '$2=="disk"' | wc -l)
  echo "Attempt $ATTEMPT/120 - disks detected: $DISK_COUNT"
  if [ "$DISK_COUNT" -ge $((REQUIRED_VOLUMES + 1)) ]; then
    break
  fi
  sleep 5
done
udevadm settle 2>/dev/null || true
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS || true

# ------------------------------------------------------------
# Device mapping: AWS device name (xvdb, xvdc ...) -> /dev/nvmeXn1
# AWS original device name vendor area (offset 3072) mein rakhta hai
# ------------------------------------------------------------
declare -A DEV_BY_KEY

get_aws_bdev() {
  DEVICE="$1"
  NAME=""
  if command -v nvme >/dev/null 2>&1; then
    NAME=$(nvme id-ctrl --raw-binary "$DEVICE" 2>/dev/null | dd bs=1 skip=3072 count=32 2>/dev/null | tr -cd 'a-z0-9/')
  fi
  echo "$NAME" | sed 's#^/dev/##'
}

for DEV in /dev/nvme*n1; do
  [ -b "$DEV" ] || continue
  # Root disk (partitions wali) skip
  [ "$(lsblk -n -o NAME "$DEV" | wc -l)" -eq 1 ] || continue
  BN=$(get_aws_bdev "$DEV")
  KEY=$(echo "$BN" | sed -E 's#^(xvd|sd|vd)##')
  echo "$DEV -> AWS device name: $BN (key: $KEY)"
  if [ -n "$KEY" ]; then
    DEV_BY_KEY["$KEY"]="$DEV"
  fi
done

USED_DEVS=""

find_by_size() {
  WANT=$(( $1 * 1073741824 ))
  MATCH=""
  COUNT=0
  while read -r N S; do
    [ "$S" = "$WANT" ] || continue
    D="/dev/$N"
    [ "$(lsblk -n -o NAME "$D" | wc -l)" -eq 1 ] || continue
    case " $USED_DEVS " in *" $D "*) continue ;; esac
    # jis disk ka AWS naam pata hai wo doosre slot ki hai
    [ -z "$(get_aws_bdev "$D")" ] || continue
    MATCH="$D"
    COUNT=$((COUNT + 1))
  done < <(lsblk -bdn -o NAME,SIZE -e 7,11)
  if [ "$COUNT" -eq 1 ]; then
    echo "$MATCH"
  fi
}

resolve_device() {
  BDEV="$1"
  SZ="$2"
  KEY=$(echo "$BDEV" | sed -E 's#^(xvd|sd)##')

  # 1. NVMe id-ctrl mapping
  if [ -n "${DEV_BY_KEY[$KEY]:-}" ]; then
    echo "${DEV_BY_KEY[$KEY]}"
    return 0
  fi

  # 2. Non-NVMe (Xen) instance types
  for CANDIDATE in "/dev/$BDEV" "/dev/xvd$KEY" "/dev/sd$KEY"; do
    if [ -b "$CANDIDATE" ]; then
      echo "$CANDIDATE"
      return 0
    fi
  done

  # 3. Unique size match (safe fallback)
  if [ -n "$SZ" ] && [ "$SZ" -gt 0 ] 2>/dev/null; then
    FOUND=$(find_by_size "$SZ")
    if [ -n "$FOUND" ]; then
      echo "$FOUND"
      return 0
    fi
  fi

  return 1
}

# ------------------------------------------------------------
# Format + fstab + mount
# ------------------------------------------------------------
process_volume() {
  DEV="$1"
  MOUNTPOINT="$2"

  echo ""
  echo "=== Processing $DEV -> $MOUNTPOINT ==="

  if [ "$MOUNTPOINT" = "/" ]; then
    echo "ERROR: root filesystem cannot be processed."
    return 1
  fi

  # ---- SWAP ----
  if [ "$MOUNTPOINT" = "SWAP" ] || [ "$MOUNTPOINT" = "swap" ]; then
    CURRENT_FS=$(blkid -o value -s TYPE "$DEV" 2>/dev/null || true)
    if [ -z "$CURRENT_FS" ]; then
      mkswap "$DEV" || return 1
    elif [ "$CURRENT_FS" != "swap" ]; then
      echo "ERROR: $DEV already has filesystem $CURRENT_FS, refusing to overwrite."
      return 1
    fi
    UUID=$(blkid -s UUID -o value "$DEV")
    [ -n "$UUID" ] || return 1
    sed -i '\|^[^#]*[[:space:]]none[[:space:]]*swap[[:space:]]|d' /etc/fstab
    echo "UUID=$UUID none swap sw 0 0" >> /etc/fstab
    swapon "$DEV" 2>/dev/null || true
    echo "SUCCESS: swap on $DEV"
    return 0
  fi

  mkdir -p "$MOUNTPOINT"

  EXISTING_FS=$(blkid -o value -s TYPE "$DEV" 2>/dev/null || true)
  FRESH=0

  if [ -z "$EXISTING_FS" ]; then
    FS_LABEL=$(echo "$MOUNTPOINT" | sed 's|^/||' | tr '/' '_' | tr -cd '[:alnum:]_-' | cut -c1-12)
    [ -n "$FS_LABEL" ] || FS_LABEL="data"
    echo "Creating XFS on $DEV (label $FS_LABEL)"
    mkfs.xfs -f -L "$FS_LABEL" "$DEV" || { echo "ERROR: mkfs.xfs failed"; return 1; }
    FRESH=1
    udevadm settle 2>/dev/null || true
  elif [ "$EXISTING_FS" != "xfs" ]; then
    echo "ERROR: $DEV has filesystem $EXISTING_FS, refusing to overwrite."
    return 1
  else
    echo "Existing XFS found, not reformatting."
  fi

  UUID=$(blkid -s UUID -o value "$DEV" 2>/dev/null || true)
  if [ -z "$UUID" ]; then
    echo "ERROR: UUID not found for $DEV"
    return 1
  fi
  echo "UUID: $UUID"

  # Purani fstab entries hatao (is mountpoint ki aur is UUID ki)
  ESCAPED_MOUNTPOINT=$(printf '%s\n' "$MOUNTPOINT" | sed 's/[.[\*^$]/\\&/g')
  sed -i "\|^[^#]*[[:space:]]$ESCAPED_MOUNTPOINT[[:space:]]|d" /etc/fstab
  sed -i "\|^[^#]*UUID=$UUID[[:space:]]|d" /etc/fstab

  # Pehle se mounted hai is hi device se?
  CUR_UUID=$(findmnt -rn -o UUID --mountpoint "$MOUNTPOINT" 2>/dev/null | tail -1 || true)

  if [ "$CUR_UUID" != "$UUID" ]; then
    # Existing data naye disk par copy karo (e.g. /usr/local)
    if [ "$FRESH" -eq 1 ] && [ -n "$(ls -A "$MOUNTPOINT" 2>/dev/null)" ]; then
      echo "Migrating existing data from $MOUNTPOINT"
      TMPMNT=$(mktemp -d)
      if mount "$DEV" "$TMPMNT"; then
        cp -a "$MOUNTPOINT"/. "$TMPMNT"/ || true
        umount "$TMPMNT"
      fi
      rmdir "$TMPMNT" 2>/dev/null || true
    fi
  fi

  echo "UUID=$UUID $MOUNTPOINT xfs defaults,nofail,x-systemd.device-timeout=30 0 2" >> /etc/fstab
  systemctl daemon-reload 2>/dev/null || true

  if [ "$CUR_UUID" = "$UUID" ]; then
    echo "$MOUNTPOINT already mounted from $DEV"
  else
    mount "$MOUNTPOINT" || { echo "ERROR: mount failed for $MOUNTPOINT"; return 1; }
  fi

  xfs_growfs "$MOUNTPOINT" >/dev/null 2>&1 || true
  echo "SUCCESS: $DEV mounted on $MOUNTPOINT"
  return 0
}

# ------------------------------------------------------------
# Slot loop
# ------------------------------------------------------------
FAILED=0

for ((i = 0; i < REQUIRED_VOLUMES; i++)); do
  BDEV="${DEVICES[$i]}"
  MP="${MOUNT_PATHS[$i]}"
  SZ="${VOLUME_SIZES[$i]}"

  DEV=$(resolve_device "$BDEV" "$SZ" || true)

  if [ -z "$DEV" ]; then
    echo "WARNING: could not resolve $BDEV for $MP"
    FAILED=$((FAILED + 1))
    continue
  fi

  USED_DEVS="$USED_DEVS $DEV"
  process_volume "$DEV" "$MP" || FAILED=$((FAILED + 1))
done

echo ""
echo "FINAL STATUS"
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS || true
df -hT || true
swapon --show || true

if [ "$FAILED" -gt 0 ]; then
  echo "Volume setup finished with $FAILED warning/error(s). Next reboot par retry hoga."
else
  systemctl disable "$RETRY_UNIT"
  echo "Volume setup completed successfully."
fi
echo "Completed: $(date)"
exit 0
