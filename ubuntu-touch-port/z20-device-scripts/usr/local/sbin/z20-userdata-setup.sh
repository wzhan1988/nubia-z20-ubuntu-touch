#!/bin/sh
# Z20 (NX627J): mount the 111GB f2fs userdata partition and relocate /home
# onto it. The stock Android data at the partition root is left untouched;
# data on the rootfs (sda8) is kept as a fallback if anything fails.
set -u
UD=/dev/disk/by-partlabel/userdata
[ -e "$UD" ] || UD=/dev/sda13
LOG=/var/log/z20-userdata.log
log() { echo "$(date '+%F %T') $*" >>"$LOG"; }

[ -e "$UD" ] || { log "skip: userdata device missing"; exit 0; }

if mountpoint -q /userdata; then
    log "/userdata already mounted"
else
    mkdir -p /mnt/z20-ud
    if ! mount -t f2fs -o noatime "$UD" /mnt/z20-ud; then
        log "ERROR: cannot mount $UD"
        exit 0
    fi
    mkdir -p /mnt/z20-ud/user-data /mnt/z20-ud/android-data/cache

    if [ -d /userdata/android-data ] && [ -z "$(ls -A /mnt/z20-ud/android-data 2>/dev/null)" ]; then
        cp -a /userdata/android-data/. /mnt/z20-ud/android-data/ && log "copied android-data"
    fi
    if [ -d /userdata/.fscrypt ] && [ ! -d /mnt/z20-ud/.fscrypt ]; then
        cp -a /userdata/.fscrypt /mnt/z20-ud/.fscrypt && log "copied .fscrypt"
    fi
    if [ ! -f /mnt/z20-ud/user-data/.z20-home-migrated ] && [ -z "$(ls -A /mnt/z20-ud/user-data 2>/dev/null)" ] && [ -n "$(ls -A /home 2>/dev/null)" ]; then
        if cp -a /home/. /mnt/z20-ud/user-data/; then
            touch /mnt/z20-ud/user-data/.z20-home-migrated
            log "copied /home -> user-data"
        else
            log "ERROR: copying /home failed, keeping rootfs copy"
        fi
    fi

    umount /mnt/z20-ud || { log "ERROR: temp umount failed"; exit 0; }
    if ! mount -t f2fs -o noatime "$UD" /userdata; then
        log "ERROR: mount at /userdata failed"
        exit 0
    fi
    log "mounted userdata at /userdata"
fi

[ -e /userdata/cache ] || ln -sfn android-data/cache /userdata/cache 2>/dev/null

if mountpoint -q /home; then
    log "/home already a mountpoint"
elif [ -f /userdata/user-data/.z20-home-migrated ]; then
    mount --bind /userdata/user-data /home && log "bound user-data -> /home" || log "ERROR: bind /home failed"
else
    log "keep /home on rootfs: migration marker missing"
fi
exit 0
