# The light inside the living room cabinet that holds the server: an IKEA
# TRADFRI LED driver, on while the cabinet's PARASOLL door sensor reads open.
# Through Home Assistant rather than a Zigbee bind, so the automation is
# visible here.
_:

let
  door = "binary_sensor.living_room_server_cabinet_door_contact";
  light = "light.living_room_server_cabinet_light";
in
{
  automations = [
    {
      id = "dafos_server_cabinet_light";
      alias = "Living Room · Server Cabinet Light";
      description = "Allume la lumière de l'armoire du serveur à l'ouverture de la porte et l'éteint à sa fermeture. Géré dans Nix (modules/nixos/services/home-assistant/server_cabinet_light.nix).";
      mode = "restart";
      triggers = [
        {
          trigger = "state";
          entity_id = door;
          # Not when the sensor comes back from unavailable (restarts)
          not_from = [
            "unavailable"
            "unknown"
          ];
          to = [
            "on"
            "off"
          ];
        }
      ];
      actions = [
        {
          alias = "Lumière selon la porte";
          action = "light.turn_{{ trigger.to_state.state }}";
          target.entity_id = light;
        }
      ];
    }
  ];
}
