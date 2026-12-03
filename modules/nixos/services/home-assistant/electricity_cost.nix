# What each metered appliance costs in electricity: today and this month, per
# device and for all of them, for the Maison dashboard's "Électricité" pop-up
# (navbar).
#
# Per device: its plug's energy today (utility_meter) × the electricity price
# (input_number.heating_electricity_price, shared with heating_cost.nix) gives
# a cost today that resets at midnight (total_increasing), so a price change
# only reprices the current day. A monthly utility_meter adds the days up, and
# the dashboard's statistics graphs sum the daily sensors with "change".
#
# input_number.electricity_month_offset picks the month the pop-up's "Par
# mois" block shows (0 = this month, 1 = last month…): its ‹ › arrows step it,
# and it falls back to this month after 5 minutes so the pop-up opens on it.
#
# The stove is here for its plug too; its pellets are in heating_cost.nix.
# laundry_dehumidifier_energy and basement_switch_energy are left out: both
# had counted nothing for a month (the dehumidifier's plug, a switch with
# nothing on it).
{ lib }:

let
  inherit (lib) concatMap concatMapStringsSep listToAttrs;

  price = "input_number.heating_electricity_price";

  # Entity ids: sensor.electricity_<id>_energy_today, _cost_today, _cost_month
  devices = [
    {
      id = "desk";
      name = "Bureau";
      energy = "sensor.desk_plug_energy";
      icon = "mdi:desk";
    }
    {
      id = "server";
      name = "Serveur";
      energy = "sensor.living_room_server_plug_energy";
      icon = "mdi:server";
    }
    {
      id = "kitchen_fridge";
      name = "Frigo cuisine";
      energy = "sensor.kitchen_fridge_plug_energy";
      icon = "mdi:fridge";
    }
    {
      id = "basement_fridge";
      name = "Frigo sous-sol";
      energy = "sensor.basement_fridge_plug_energy";
      icon = "mdi:fridge-outline";
    }
    {
      id = "dishwasher";
      name = "Lave-vaisselle";
      energy = "sensor.kitchen_dishwasher_plug_summation_delivered";
      icon = "mdi:dishwasher";
    }
    {
      id = "washing_machine";
      name = "Lave-linge";
      energy = "sensor.laundry_washing_machine_summation_delivered";
      icon = "mdi:washing-machine";
    }
    {
      id = "dryer";
      name = "Sèche-linge";
      energy = "sensor.laundry_dryer_summation_delivered";
      icon = "mdi:tumble-dryer";
    }
    {
      id = "veranda_tv";
      name = "TV véranda";
      energy = "sensor.veranda_tv_plug_summation_delivered";
      icon = "mdi:television";
    }
    {
      id = "veranda";
      name = "Prise véranda";
      energy = "sensor.veranda_plug_energy";
      icon = "mdi:power-socket-fr";
    }
    {
      id = "bed";
      name = "Lit";
      energy = "sensor.bedroom_bed_plug_energy";
      icon = "mdi:bed";
    }
    {
      # The former bedroom portable A/C plug, by the stove since 2026-12-03
      id = "ash_vacuum";
      name = "Aspirateur cendres";
      energy = "sensor.living_room_ash_vacuum_energy";
      icon = "mdi:vacuum";
    }
    {
      id = "stove";
      name = "Poêle (électricité)";
      energy = "sensor.living_room_stove_summation_delivered";
      icon = "mdi:fireplace";
    }
    {
      id = "battery_charger";
      name = "Chargeur de batteries";
      energy = "sensor.basement_battery_charger_energy";
      icon = "mdi:battery-charging";
    }
    {
      id = "vacuum";
      name = "Aspirateur";
      energy = "sensor.basement_vacuum_plug_energy";
      icon = "mdi:robot-vacuum";
    }
  ];

  energyToday = d: "sensor.electricity_${d.id}_energy_today";
  costToday = d: "sensor.electricity_${d.id}_cost_today";

  # No `name`: a utility_meter's entity id follows its name when it has one.
  meter = key: source: cycle: {
    name = key;
    value = { inherit source cycle; };
  };
in
{
  utility_meter = listToAttrs (
    concatMap (d: [
      (meter "electricity_${d.id}_energy_today" d.energy "daily")
      (meter "electricity_${d.id}_cost_month" (costToday d) "monthly")
    ]) devices
    ++ [ (meter "electricity_total_cost_month" "sensor.electricity_total_cost_today" "monthly") ]
  );

  input_number.electricity_month_offset = {
    name = "Électricité · Mois affiché";
    icon = "mdi:calendar-month";
    min = 0;
    max = 12;
    step = 1;
    mode = "box";
  };

  automations = [
    {
      id = "dafos_electricity_month_offset_reset";
      alias = "Électricité · Retour au mois en cours";
      description = "Remet la page Électricité sur le mois en cours 5 min après le dernier changement de mois. Géré dans Nix (modules/nixos/services/home-assistant/electricity_cost.nix).";
      mode = "single";
      triggers = [
        {
          trigger = "state";
          entity_id = "input_number.electricity_month_offset";
          "for".minutes = 5;
        }
      ];
      conditions = [
        {
          condition = "numeric_state";
          entity_id = "input_number.electricity_month_offset";
          above = 0;
        }
      ];
      actions = [
        {
          action = "input_number.set_value";
          target.entity_id = "input_number.electricity_month_offset";
          data.value = 0;
        }
      ];
    }
  ];

  templates = [
    {
      sensor =
        map (d: {
          name = "${d.name} · Coût aujourd'hui";
          unique_id = "dafos.sensor.electricity_${d.id}_cost_today";
          default_entity_id = costToday d;
          inherit (d) icon;
          unit_of_measurement = "€";
          state_class = "total_increasing";
          # Unavailable, not 0, while the meter has no value (startup): a dip
          # to 0 would count as a reset and add the whole day again.
          state = "{{ (states('${energyToday d}') | float * states('${price}') | float) | round(2) }}";
          availability = "{{ has_value('${price}') and has_value('${energyToday d}') }}";
        }) devices
        ++ [
          {
            name = "Électricité · Coût aujourd'hui";
            unique_id = "dafos.sensor.electricity_total_cost_today";
            default_entity_id = "sensor.electricity_total_cost_today";
            icon = "mdi:lightning-bolt";
            unit_of_measurement = "€";
            state_class = "total_increasing";
            # The meters reset one by one at midnight, and each step down would
            # count as a reset adding the rest again: hold 0 for that minute.
            state = "{{ 0 if now().hour == 0 and now().minute == 0 else ((${
              concatMapStringsSep " + " (d: "states('${energyToday d}') | float(0)") devices
            }) * states('${price}') | float) | round(2) }}";
            availability = "{{ has_value('${price}') and ${
              concatMapStringsSep " and " (d: "has_value('${energyToday d}')") devices
            } }}";
          }
        ];
    }
  ];

  inherit devices;
}
