# The extra actions of the IKEA RODRET switches, read from their Zigbee2MQTT
# messages. Their on/off and dimming go through a direct Zigbee bind to the
# room's group and need nothing here; Home Assistant only adds double presses.
# The stove remote has no bind: Home Assistant does all of it.
#
# They replace UI automations built on the damru and EPMatt blueprints
# (2026-10-23): damru's derived the Zigbee address from the device for ZHA and
# logged "list object has no element 1 … ieee_id_long" on every press.
#
# A RODRET has no double press of its own: a press waits `window` for a second
# one. The automation is `single`, so the second press does not start a new
# run; the waiting one catches it.
_:

let
  window = 600; # ms between the two presses of a double press

  switches = [
    {
      id = "desk_switch";
      alias = "Desk · Switch";
      onDouble = [ { action = "script.power_on_desk_plug_and_turn_on_dafbox"; } ];
    }
    {
      id = "desk_switch_desk_side";
      alias = "Desk · Switch Desk Side";
      onDouble = [ { action = "script.power_on_desk_plug_and_turn_on_dafbox"; } ];
    }
    {
      # The former "Véranda · Switch" (the veranda kept its BILRESA,
      # ./bilresa.nix), next to the stove since 2026-11-26 and bound to
      # nothing: both buttons go through the heating controller, which keeps
      # its guards (45 min cooldown, plug back on before the IR command).
      id = "living_room_stove_remote";
      alias = "Living Room · Stove Remote";
      description = "Bouton I : allumer le poêle, bouton O : l'éteindre (événements heating_stove_on / heating_stove_off du contrôleur de chauffage). Aucun bind Zigbee. Géré dans Nix (modules/nixos/services/home-assistant/rodret.nix).";
      on = [ { event = "heating_stove_on"; } ];
      off = [ { event = "heating_stove_off"; } ];
    }
  ];

  automation =
    {
      id,
      alias,
      description ? null,
      onDouble ? [ ],
      offDouble ? [ ],
      on ? [ ],
      off ? [ ],
    }:
    let
      topic = "zigbee2mqtt/${alias}";

      # The second press of the same button within the window
      again = button: {
        wait_for_trigger = [
          {
            trigger = "mqtt";
            inherit topic;
            value_template = "{{ value_json.action | default('') }}";
            payload = button;
          }
        ];
        timeout.milliseconds = window;
        continue_on_timeout = true;
      };

      button = name: single: double: {
        alias = "Appui ${name}";
        conditions = [
          {
            condition = "template";
            value_template = "{{ trigger.payload_json.action == '${name}' }}";
          }
        ];
        sequence =
          if double == [ ] then
            single
          else
            [
              (again name)
              {
                "if" = [
                  {
                    condition = "template";
                    value_template = "{{ wait.trigger is not none }}";
                  }
                ];
                "then" = double;
              }
              # A single press: nothing more, or its own action
            ]
            ++ (
              if single == [ ] then
                [ ]
              else
                [
                  {
                    "if" = [
                      {
                        condition = "template";
                        value_template = "{{ wait.trigger is none }}";
                      }
                    ];
                    "then" = single;
                  }
                ]
            );
      };
    in
    {
      id = "dafos_rodret_${id}";
      alias = "${alias} · Extras";
      description =
        if description != null then
          description
        else
          "Doubles appuis${
            if off != [ ] then " et second appui sur off" else ""
          } du RODRET ${alias} ; marche/arrêt et variation passent par un bind Zigbee direct. Géré dans Nix (modules/nixos/services/home-assistant/rodret.nix).";
      mode = "single";
      max_exceeded = "silent";
      triggers = [
        {
          trigger = "mqtt";
          inherit topic;
        }
      ];
      conditions = [
        {
          condition = "template";
          value_template = "{{ (trigger.payload_json.action | default('')) in ['on', 'off'] }}";
        }
      ];
      actions = [
        {
          choose = builtins.filter (b: b.sequence != [ ]) [
            (button "on" on onDouble)
            (button "off" off offDouble)
          ];
        }
      ];
    };
in
{
  automations = map automation switches;
}
