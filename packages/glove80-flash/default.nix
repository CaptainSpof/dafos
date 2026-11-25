# Build the Glove80 firmware (glove80/ in the dafos checkout) and flash both
# halves: the only manual step left is putting each half in its bootloader.
{
  writeShellApplication,
  util-linux,
  udisks,
  ...
}:

writeShellApplication {
  name = "glove80-flash";
  runtimeInputs = [
    util-linux # findmnt
    udisks # udisksctl
  ];
  text = ''
    repo=''${DAFOS_DIR:-$HOME/.config/dafos}
    out=$(nix-build --no-out-link "$repo/glove80")
    uf2=$out/glove80.uf2
    echo "Firmware: $uf2"

    flash() {
      local label=$1 side=$2 key=$3 dev=/dev/disk/by-label/$1 mnt="" i
      echo
      echo "== $side half: plug it in over USB, then hold Magic and tap $key."
      echo "   Waiting for the $label drive..."
      until [ -e "$dev" ]; do sleep 0.5; done

      # Give an automounter a few seconds, then mount it ourselves.
      for i in $(seq 10); do
        mnt=$(findmnt -nro TARGET "$dev" || true)
        [ -n "$mnt" ] && break
        [ "$i" = 6 ] && udisksctl mount --no-user-interaction -b "$dev" >/dev/null || true
        sleep 0.5
      done
      if [ -z "$mnt" ]; then
        echo "Could not mount $dev; copy $uf2 onto it by hand." >&2
        exit 1
      fi

      # The board reboots as soon as it has the image, so the copy may end
      # with an I/O error that is not a failure.
      cp "$uf2" "$mnt/" 2>/dev/null || true
      echo "   Copied, waiting for the reboot..."
      until [ ! -e "$dev" ]; do sleep 0.5; done
      echo "   $side half flashed."
    }

    flash GLV80LHBOOT Left "the Esc key (outer home row)"
    flash GLV80RHBOOT Right "the ' key (outer home row)"
    echo
    echo "Done: both halves run the new firmware."
  '';
}
