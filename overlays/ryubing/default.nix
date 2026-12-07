# Ryubing 1.3.3 only registers acc:u0 TrySelectUserWithoutInteraction at command
# 51. Firmware 19.0.0 moved it to command 52, so any game built against a 19.x+
# SDK throws ServiceNotImplementedException and SIGABRTs the emulator a few
# seconds into boot (seen with EA Sports FC 26 on dafbox). Upstream master still
# has not added 52; drop this once it does.
#
# Launched from a Steam shortcut, Steam hides the physical pads from SDL and
# shows only its "Steam Virtual Gamepad"s, which share one GUID and so swap
# Ryujinx ids with SDL's enumeration order; outside Steam they are hidden
# instead. Dropping Steam's two SDL variables makes Ryujinx see the same raw
# pads (stable per-model ids) whether or not Steam launched it.
_:

_final: prev:

{
  ryubing = prev.ryubing.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./account-cmd52.patch ];
    makeWrapperArgs = (old.makeWrapperArgs or [ ]) ++ [
      "--unset"
      "SDL_GAMECONTROLLER_IGNORE_DEVICES"
      "--unset"
      "SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD"
    ];
  });
}
