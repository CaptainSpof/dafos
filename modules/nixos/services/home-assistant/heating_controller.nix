# Global · Heating Controller, moved from the UI to Nix on 2026-10-23 with its
# behaviour unchanged (the generated config was checked equal to the UI one).
#
# Single owner of the heating: radiator valves, pellet stove, Netatmo
# away/schedule and boiler boosts. State-based: every trigger recomputes each
# room's target from the room table below, so a restart or a missed trigger
# self-heals. Season = binary_sensor.global_is_cold_season (select.dafnanterre
# == Hiver). Stove is driven through the Broadlink IR remote
# (remote.living_room_universal_remote, device poele, command power, long
# press = 15 repeats), only on events (06:00 at the earliest, or one hour
# before a dafphone alarm set between 06:00 and 10:00, back home, season →
# Hiver; 22:45, heating away, nobody home for 1 h, heating_stove_off event
# from the bedroom NFC tag; input_button.heating_stove_on_off on the
# dashboard: off if burning, else on), so a manual change sticks. Automatic starts only happen below 19
# °C in the living room (sensor.living_room_current_temperature, Netatmo);
# once it has burned 1 h, the stove is stopped when the living room has been ≥
# 19.5 °C for 10 min before 20:30, then 1 °C above the Netatmo night setpoint
# (stove-warm). During the day it is relit when the living
# room has been below 18.5 °C for 10 min (stove-cold), from the morning start until 21:00; no
# automatic start after 21:00 (too late in the evening), manual starts still
# work. To save the idle draw the plug is cut once the stove has been off and
# cool for 15 min (or powered 20 min without starting), and switched back on 3
# min before an IR start; it is never cut while burning. Out of season valves
# sit at 7°C. The heating pop-up's "Mode chauffage" (input_select.heating_mode)
# has three states: Auto, Absent (set by the "Heating Off" notification
# button) and Retour imminent. Absent, the long-absence setting, is only ever
# chosen by hand: every valve at 12 °C (away_temp), Netatmo on away, stove
# off. Auto once nobody has been home for 1 h puts every valve at its eco
# target, Netatmo on away and stops the stove; Netatmo goes back to its
# schedule when someone is back.
# Retour imminent overrides away to preheat: Netatmo on its schedule, every
# room heated as if occupied, stove left alone. It goes back to Auto once
# someone is home, or after 3 h. Boiler boost:
# a valve has been heating at least 1 °C below its target for 10 min while
# the Netatmo is idle on its schedule -> Netatmo +2°C for 30 min, at most once
# every 2 h.
#
# Stove first, boiler as backup (2026-11-10, measured: the boiler ran ~46 h a
# cold week, 54 % of it the morning schedule before the stove lit, 26 %
# boosts): at 05:00 Netatmo is held at 16 °C until an hour after the stove's
# morning start (stove_warmup_end), released early if the stove fails to light;
# morning comfort windows start at "wake" (the stove start, not before
# early_morning); the Netatmo app's day setpoint is 17 °C and the stove keeps
# the living room at 18.5-19.5 °C. Before/after comparison: heating_cost.nix
# (cost per degree-day). It
# superseded the per-room Radiator Controllers, Living Room · Stove Controller
# and Global · Notify When Thermostats Demand Heating (deleted 2026-10-20).
#
# Room table: valve, presence entities, comfort windows (input_datetime ids or
# "HH:MM" or "wake", wrapping past midnight; an optional third element
# overrides comfort for that window, first match wins), comfort/eco
# temperatures, optional occupancy sensors (comfort windows then heat only while
# the room itself is occupied, override windows only need presence); ground_floor
# rooms stay on eco while only the desk is in use (ground_idle below). Change
# heating behaviour here, not with per-room automations.
_:

let
  rooms = [
    {
      name = "Chambre";
      climate = "climate.bedroom_radiator_thermostat";
      presence = [
        "person.cedric_da_fonseca"
      ];
      # Comfort only while he is in the room (radar, held while the door is
      # shut: ./bedroom_presence.nix); the night set-back only needs him home.
      occupancy = [
        "binary_sensor.bedroom_presence"
      ];
      windows = [
        [
          "input_datetime.early_evening"
          "input_datetime.night"
        ]
        [
          "input_datetime.night"
          "wake"
          16
        ]
        [
          "wake"
          "input_datetime.late_morning"
        ]
      ];
      comfort = 16;
      eco = 16;
    }
    {
      name = "Salle de bain";
      climate = "climate.bathroom_radiator";
      presence = [
        "person.cedric_da_fonseca"
      ];
      windows = [
        [
          "wake"
          "input_datetime.noon"
        ]
      ];
      comfort = 16;
      eco = 12;
    }
    {
      name = "Cuisine";
      climate = "climate.kitchen_radiator_thermostat";
      ground_floor = true;
      presence = [
        "binary_sensor.global_maybe_home_occupied"
      ];
      windows = [
        [
          "wake"
          "input_datetime.early_afternoon"
        ]
        [
          "input_datetime.early_evening"
          "input_datetime.late_evening"
        ]
      ];
      comfort = 18;
      eco = 12;
    }
    {
      name = "Véranda";
      climate = "climate.veranda_radiator";
      ground_floor = true;
      presence = [
        "binary_sensor.global_maybe_home_occupied"
      ];
      windows = [
        [
          "wake"
          "input_datetime.early_afternoon"
        ]
        [
          "input_datetime.early_evening"
          "input_datetime.late_evening"
        ]
      ];
      comfort = 18;
      eco = 12;
    }
    {
      name = "Chambre Parents";
      climate = "climate.parents_bedroom_radiator";
      presence = [
        "person.joaquim_da_fonseca"
        "person.myriam_da_fonseca"
        "person.johan"
      ];
      windows = [
        [
          "06:00"
          "09:30"
        ]
        [
          "19:00"
          "22:00"
        ]
      ];
      arrival_comfort = "person.johan";
      comfort = 16;
      eco = 15;
    }
    {
      name = "Bureau";
      climate = "climate.desk_radiator_thermostat";
      # Somebody at dafbox (./desk_presence.nix); device_tracker.dafbox
      # stayed home all day, so the desk was heated while nobody sat there.
      presence = [
        "binary_sensor.desk_dafbox_in_use"
      ];
      windows = [
        [
          "input_datetime.early_morning"
          "input_datetime.night"
        ]
      ];
      comfort = 16;
      eco = 15;
    }
  ];

  valves = map (r: r.climate) rooms;

  # Sets `start`: the stove's morning start, one hour before a dafphone alarm
  # set between 06:00 and 10:00 today, else 06:00.
  stoveStart = "{% set a = states('sensor.dafphone_next_alarm') | as_datetime(none) %}{% set a = a | as_local if a is not none else none %}{% set al = a.strftime('%H:%M') if a is not none and a.date() == now().date() else '' %}{% set start = ['06:00', (a - timedelta(hours=1)).strftime('%H:%M')] | max if '06:00' <= al <= '10:00' else '06:00' %}";

  # Netatmo setpoint from 05:00 until an hour after the stove's morning start
  # (stove_warmup_end); its schedule used to go to 18 °C at 05:30 and ran the
  # boiler until ~08:50 every day, half of all boiler hours.
  morningHoldTemp = 16;

  # A valve wants heat when it is heating and its room is at least 1 °C below
  # the valve's target: TRVs report `heating` 0.1 °C short, which alone would
  # fire the whole Netatmo loop for one room all night. It was 0.5 °C until
  # 2026-11-10; the bedroom then sat 0.6-1.7 °C short every morning and got a
  # boost every hour.
  wantsHeat =
    c:
    "(is_state_attr(${c}, 'hvac_action', 'heating') and state_attr(${c}, 'temperature') | float(0) - state_attr(${c}, 'current_temperature') | float(99) >= 1)";
  valvesWantingHeat = "{% set ns = namespace(n=0) %}{% for c in ${builtins.toJSON valves} %}{% if ${wantsHeat "c"} %}{% set ns.n = ns.n + 1 %}{% endif %}{% endfor %}";
in
{
  input_select.heating_mode = {
    name = "Chauffage · Mode";
    icon = "mdi:home-switch-outline";
    options = [
      "Auto"
      "Absent"
      "Retour imminent"
    ];
  };

  # Hours somebody was home over the last hour; 0 means the house has been
  # empty for an hour. Entity id: sensor.heating_home_occupied_last_hour.
  platformSensors = [
    {
      platform = "history_stats";
      name = "Heating home occupied last hour";
      unique_id = "dafos.sensor.heating_home_occupied_last_hour";
      entity_id = "binary_sensor.global_home_is_occupied";
      state = "on";
      type = "time";
      start = "{{ now() - timedelta(hours=1) }}";
      end = "{{ now() }}";
    }
  ];

  automations = [
    {
      id = "dafos_heating_controller";
      alias = "Global · Heating Controller";
      description = "Seul maître du chauffage : vannes des radiateurs, poêle à granulés, absence/planning Netatmo et relances de la chaudière. Géré dans Nix (modules/nixos/services/home-assistant/heating_controller.nix), où tout le fonctionnement est documenté.";
      triggers = [
        {
          trigger = "time";
          id = "slot";
          at = [
            "input_datetime.early_morning"
            "input_datetime.late_morning"
            "input_datetime.noon"
            "input_datetime.early_afternoon"
            "input_datetime.early_evening"
            "input_datetime.late_evening"
            "input_datetime.night"
            "06:00:00"
            "09:30:00"
            "19:00:00"
            "22:00:00"
            "22:45:00"
          ];
        }
        {
          trigger = "state";
          id = "presence";
          entity_id = [
            "person.cedric_da_fonseca"
            "person.joaquim_da_fonseca"
            "person.myriam_da_fonseca"
            "person.johan"
            "binary_sensor.desk_dafbox_in_use"
            "binary_sensor.heating_ground_floor_idle"
            "binary_sensor.global_maybe_home_occupied"
            "binary_sensor.global_home_is_occupied"
          ]
          ++ builtins.concatMap (r: r.occupancy or [ ]) rooms;
          not_to = [
            "unavailable"
            "unknown"
          ];
        }
        {
          trigger = "time";
          id = "morning-hold";
          at = "05:00:00";
        }
        {
          trigger = "state";
          id = "season";
          entity_id = "binary_sensor.global_is_cold_season";
          not_to = [
            "unavailable"
            "unknown"
          ];
        }
        {
          trigger = "state";
          id = "mode";
          entity_id = "input_select.heating_mode";
          not_to = [
            "unavailable"
            "unknown"
          ];
        }
        {
          alias = "Personne à la maison depuis une heure (lu dans l'historique, un redémarrage ne remet donc pas le compteur à zéro)";
          trigger = "template";
          id = "house-empty";
          value_template = "{{ is_state('binary_sensor.global_home_is_occupied', 'off') and states('sensor.heating_home_occupied_last_hour') | float(1) < 0.02 }}";
        }
        {
          trigger = "state";
          id = "return-soon-timeout";
          entity_id = "input_select.heating_mode";
          to = "Retour imminent";
          for = {
            hours = 3;
          };
        }
        # A valve comes back. After an HA restart the valves stay `unknown`
        # until Zigbee2MQTT republishes (~1 min), so the start recompute skips
        # them all; leaving `unknown` must re-run it too.
        {
          trigger = "state";
          id = "valve-back";
          entity_id = valves;
          from = [
            "unavailable"
            "unknown"
          ];
          not_to = [
            "unavailable"
            "unknown"
          ];
        }
        {
          trigger = "event";
          id = "reapply";
          event_type = "heating_reapply";
        }
        {
          trigger = "homeassistant";
          id = "start";
          event = "start";
        }
        {
          trigger = "template";
          id = "boost";
          value_template = ''
            ${valvesWantingHeat}
            {{ is_state('binary_sensor.global_is_cold_season', 'on')
               and state_attr('climate.sejour', 'hvac_action') == 'idle'
               and ns.n > 0 }}'';
          for = {
            minutes = 10;
          };
        }
        {
          trigger = "time_pattern";
          id = "boost";
          minutes = "/15";
        }
        {
          trigger = "event";
          id = "stove-off";
          event_type = "heating_stove_off";
        }
        {
          trigger = "state";
          id = "stove-idle";
          entity_id = "binary_sensor.living_room_stove_is_maybe_burning";
          to = "off";
          for = {
            minutes = 15;
          };
        }
        {
          trigger = "state";
          id = "stove-idle";
          entity_id = "switch.living_room_stove_switch";
          to = "on";
          for = {
            minutes = 20;
          };
        }
        {
          trigger = "event";
          id = "stove-on";
          event_type = "heating_stove_on";
        }
        {
          trigger = "state";
          id = "stove-toggle";
          entity_id = "input_button.heating_stove_on_off";
          not_to = [
            "unavailable"
          ];
        }
        {
          trigger = "template";
          id = "stove-warm";
          alias = "Salon à 19,5 °C depuis 10 min avant 20:30 (le poêle tient le salon, Netatmo n'est qu'en secours), ensuite 1 °C au-dessus de la consigne Netatmo de nuit ; le poêle a brûlé au moins 1 h ; la véranda prend le relais quand Netatmo est hors ligne";
          value_template = ''
            {% set last = states('input_datetime.heating_last_stove_command') | as_datetime(none) %}
            {% set temp = (states('sensor.living_room_current_temperature') | float(none) if has_value('sensor.living_room_current_temperature') else states('sensor.veranda_temperature_sensor_temperature') | float(none)) %}
            {% set target = state_attr('climate.sejour', 'temperature') | float(19) %}
            {% set limit = 19.5 if now().strftime('%H:%M') < '20:30' else [target + 1, 19.5] | min %}
            {{ temp is not none and temp >= limit
               and is_state('binary_sensor.living_room_stove_is_maybe_burning', 'on')
               and (last is none or now() - last | as_local > timedelta(hours=1)) }}'';
          for = {
            minutes = 10;
          };
        }
        {
          trigger = "template";
          id = "stove-cold";
          # Only true between the morning start and 21:00, so it goes false
          # every evening and fires again the next morning: when the room was
          # already cold at 21:00 it stayed true all night and day, and a
          # missed stove-morning (alarm dismissed after 06:00, start moved
          # into the past) left the stove off all day (2026-11-26).
          alias = "Salon refroidi sous 18,5 °C depuis 10 min, entre l'allumage du matin et 21:00, poêle éteint, dernière commande il y a plus de 45 min (se réarme tout seul une fois le délai passé, et chaque matin)";
          value_template = ''
            {% set last = states('input_datetime.heating_last_stove_command') | as_datetime(none) %}
            ${stoveStart}
            {{ start <= now().strftime('%H:%M') < '21:00'
               and (states('sensor.living_room_current_temperature') | float(none) if has_value('sensor.living_room_current_temperature') else states('sensor.veranda_temperature_sensor_temperature') | float(none)) | float(99) < 18.5
               and is_state('binary_sensor.living_room_stove_is_maybe_burning', 'off')
               and (last is none or now() - last | as_local > timedelta(minutes=45)) }}'';
          for = {
            minutes = 10;
          };
        }
        {
          trigger = "state";
          id = "stove-state";
          entity_id = "binary_sensor.living_room_stove_is_maybe_burning";
          not_from = [
            "unavailable"
            "unknown"
          ];
          not_to = [
            "unavailable"
            "unknown"
          ];
        }
        {
          trigger = "template";
          id = "stove-morning";
          alias = "Allumage du poêle le matin : 06:00, ou une heure avant un réveil dafphone réglé entre 06:00 et 10:00";
          value_template = "${stoveStart}{{ now().strftime(\"%H:%M\") == start }}";
        }
      ];
      conditions = [ ];
      actions = [
        {
          alias = "Après un redémarrage, attendre l'historique de présence avant de décider quoi que ce soit (d'ici là, la maison compterait comme occupée)";
          "if" = [
            {
              condition = "trigger";
              id = "start";
            }
          ];
          "then" = [
            {
              wait_template = "{{ has_value('sensor.heating_home_occupied_last_hour') }}";
              timeout = {
                minutes = 3;
              };
              continue_on_timeout = true;
            }
          ];
        }
        {
          alias = "Netatmo suit l'absence : dès qu'il n'est pas d'accord avec le contrôleur (un redémarrage ou un déclencheur manqué ne doit pas laisser la chaudière sur le planning dans une maison vide). Seul le mode absence est touché, un réglage Netatmo manuel est laissé tel quel";
          "if" = [
            {
              condition = "template";
              value_template = "{{ trigger.id in ['mode', 'house-empty'] or (away and not is_state_attr('climate.sejour', 'preset_mode', 'away')) or (not away and is_state_attr('climate.sejour', 'preset_mode', 'away')) }}";
            }
          ];
          "then" = [
            {
              action = "climate.set_preset_mode";
              continue_on_error = true;
              target = {
                entity_id = "climate.sejour";
              };
              data = {
                preset_mode = "{{ 'away' if away else 'schedule' }}";
              };
            }
          ];
        }
        {
          choose = [
            {
              alias = "Le poêle a changé d'état : ses avertissements (pas démarré / pas éteint) ne sont plus d'actualité";
              conditions = [
                {
                  condition = "trigger";
                  id = "stove-state";
                }
              ];
              sequence = [
                {
                  action = "notify.mobile_app_dafphone";
                  data = {
                    message = "clear_notification";
                    data = {
                      tag = "heating_stove";
                    };
                  };
                }
                {
                  stop = "Stove warning cleared";
                }
              ];
            }
            {
              alias = "Matin : Netatmo tenu à 16 °C jusqu'à une heure après l'allumage du poêle (réveil − 1 h, 06:00 sans réveil). Le poêle chauffe le salon, la chaudière ne prend le relais qu'ensuite ; Netatmo revient tout seul à son planning à la fin du maintien, et la relance chaudière attend jusque-là (elle exige le planning)";
              conditions = [
                {
                  condition = "trigger";
                  id = "morning-hold";
                }
                {
                  condition = "template";
                  value_template = ''
                    {{ season and not away and not returning
                       and state_attr('climate.sejour', 'preset_mode') == 'schedule'
                       and now().strftime('%H:%M') < stove_warmup_end }}'';
                }
              ];
              sequence = [
                {
                  action = "netatmo.set_temperature_with_time_period";
                  continue_on_error = true;
                  target = {
                    entity_id = "climate.sejour";
                  };
                  data = {
                    target_temperature = morningHoldTemp;
                    time_period = "{% set s = (today_at(stove_warmup_end) - now()).total_seconds() | int %}{{ '%02d:%02d:00' % (s // 3600, (s % 3600) // 60) }}";
                  };
                }
                {
                  stop = "Morning hold set";
                }
              ];
            }
            {
              alias = "Relance chaudière — une vanne demande de la chaleur mais la chaudière est à l'arrêt";
              conditions = [
                {
                  condition = "trigger";
                  id = "boost";
                }
                {
                  alias = "Toujours vrai maintenant (la relance time_pattern ne le garantit pas)";
                  condition = "template";
                  value_template = ''
                    ${valvesWantingHeat}
                    {{ season and not away
                       and state_attr('climate.sejour', 'hvac_action') == 'idle'
                       and state_attr('climate.sejour', 'preset_mode') == 'schedule'
                       and ns.n > 0 }}'';
                }
                {
                  alias = "Au plus une relance toutes les 2 h";
                  condition = "template";
                  value_template = "{% set last = states('input_datetime.heating_last_boiler_boost') | as_datetime(none) %} {{ last is none or now() - last | as_local > timedelta(hours=2) }}";
                }
              ];
              sequence = [
                {
                  variables = {
                    cold_rooms = ''
                      {% set ns = namespace(n=[]) %}{% for r in rooms %}{% set c = r.climate %}{% if ${wantsHeat "c"} %}{% set ns.n = ns.n + [r.name] %}{% endif %}{% endfor %}
                      {{ ns.n }}'';
                    boost_temp = "{{ [ (state_attr('climate.sejour', 'current_temperature') | float(18)) + 2, 30 ] | min }}";
                  };
                }
                {
                  action = "netatmo.set_temperature_with_time_period";
                  target = {
                    entity_id = "climate.sejour";
                  };
                  data = {
                    target_temperature = "{{ boost_temp }}";
                    time_period = "00:30:00";
                  };
                }
                {
                  action = "input_datetime.set_datetime";
                  target = {
                    entity_id = "input_datetime.heating_last_boiler_boost";
                  };
                  data = {
                    datetime = "{{ now().strftime('%Y-%m-%d %H:%M:%S') }}";
                  };
                }
                {
                  action = "notify.mobile_app_dafphone";
                  data = {
                    title = "🔥 Chaudière relancée 30 min";
                    message = "{{ cold_rooms | join(', ') }} {{ 'demandent' if cold_rooms | count > 1 else 'demande' }} de la chaleur (Séjour → {{ boost_temp }}°C).";
                    data = {
                      tag = "heating_boost";
                      channel = "Chauffage";
                      notification_icon = "mdi:fire";
                      group = "Chauffage";
                      timeout = 1800;
                    };
                  };
                }
              ];
            }
            {
              alias = "Poêle au repos — couper la consommation de veille de la prise une fois le poêle éteint et froid";
              conditions = [
                {
                  condition = "trigger";
                  id = "stove-idle";
                }
                {
                  condition = "state";
                  entity_id = "switch.living_room_stove_switch";
                  state = "on";
                }
                {
                  condition = "state";
                  entity_id = "binary_sensor.living_room_stove_is_maybe_burning";
                  state = "off";
                }
                {
                  condition = "template";
                  value_template = ''
                    {% set last = states('input_datetime.heating_last_stove_command') | as_datetime(none) %} {{ states('sensor.living_room_stove_power') | float(0) < 30
                       and (last is none or now() - last | as_local > timedelta(minutes=20)) }}'';
                }
              ];
              sequence = [
                {
                  action = "switch.turn_off";
                  target = {
                    entity_id = "switch.living_room_stove_switch";
                  };
                }
              ];
            }
            {
              alias = "Retour imminent, personne revenu après 3 h : retour en Auto (ce changement relance le contrôleur, qui repasse en absence)";
              conditions = [
                {
                  condition = "trigger";
                  id = "return-soon-timeout";
                }
              ];
              sequence = [
                {
                  action = "input_select.select_option";
                  target = {
                    entity_id = "input_select.heating_mode";
                  };
                  data = {
                    option = "Auto";
                  };
                }
                {
                  stop = "Return soon expired";
                }
              ];
            }
            {
              alias = "Vérifications relance / poêle au repos / maintien du matin sans rien à faire : s'arrêter ici, sans passer au recalcul des pièces (il écraserait les réglages manuels des vannes toutes les 15 min)";
              conditions = [
                {
                  condition = "trigger";
                  id = [
                    "boost"
                    "stove-idle"
                    "morning-hold"
                  ];
                }
              ];
              sequence = [
                {
                  stop = "Nothing to do";
                }
              ];
            }
          ];
          default = [
            {
              alias = "Quelqu'un est là : le retour imminent a fait son travail";
              "if" = [
                {
                  condition = "state";
                  entity_id = "input_select.heating_mode";
                  state = "Retour imminent";
                }
                {
                  condition = "state";
                  entity_id = "binary_sensor.global_home_is_occupied";
                  state = "on";
                }
              ];
              "then" = [
                {
                  action = "input_select.select_option";
                  target = {
                    entity_id = "input_select.heating_mode";
                  };
                  data = {
                    option = "Auto";
                  };
                }
              ];
            }
            {
              alias = "Vannes des radiateurs";
              repeat = {
                for_each = "{{ rooms }}";
                sequence = [
                  # One variables step per dependency level: Nix emits attrset
                  # keys sorted, and HA renders a block in that order, so a
                  # variable can only use those sorting before it (target ran
                  # before window_temp and failed on every run).
                  {
                    variables = {
                      hm = "{{ now().strftime('%H:%M') }}";
                      # Somebody in the room itself; rooms without occupancy
                      # sensors, or whose sensors are all down, count as
                      # occupied (presence alone decides).
                      occupied = ''
                        {% set o = repeat.item.get('occupancy', []) %}
                        {{ o | select('has_value') | list | count == 0
                           or o | select('is_state', 'on') | list | count > 0 }}'';
                    };
                  }
                  {
                    variables = {
                      # A window's start or end may be "wake" (see wake
                      # below). A window without its own temperature heats to
                      # comfort, and only while the room is occupied; one with
                      # its own temperature (the bedroom's night set-back) only
                      # needs presence.
                      window_temp = ''
                        {% set ns = namespace(t=0) %} {% for w in repeat.item.windows %}
                          {% set s = wake if w[0] == 'wake' else (states(w[0])[:5] if w[0].startswith('input_datetime.') else w[0]) %}
                          {% set e = wake if w[1] == 'wake' else (states(w[1])[:5] if w[1].startswith('input_datetime.') else w[1]) %}
                          {% if ns.t == 0 and ((s <= e and s <= hm < e) or (s > e and (hm >= s or hm < e))) %}{% set ns.t = w[2] if w | count > 2 else (repeat.item.comfort if occupied | bool else -1) %}{% endif %}
                        {% endfor %} {{ ns.t }}'';
                      present = "{{ returning or (not (ground_idle and repeat.item.get('ground_floor', false)) and repeat.item.presence | select('is_state', ['home', 'on']) | list | count > 0) }}";
                      arrival = ''
                        {% set p = repeat.item.get('arrival_comfort') %} {{ p is not none and is_state(p, 'home')
                           and now() - states[p].last_changed < timedelta(hours=3) }}'';
                    };
                  }
                  {
                    variables.target = "{% if not season %}{{ off_season_temp }} {% elif absent %}{{ away_temp }} {% elif away %}{{ repeat.item.eco }} {% elif present | bool and window_temp | float(0) > 0 %}{{ window_temp }} {% elif arrival | bool %}{{ repeat.item.comfort }} {% else %}{{ repeat.item.eco }}{% endif %}";
                  }
                  {
                    "if" = [
                      {
                        condition = "template";
                        value_template = ''
                          {{ states(repeat.item.climate) not in ['unavailable', 'unknown']
                             and (is_state(repeat.item.climate, 'off')
                                  or state_attr(repeat.item.climate, 'temperature') | float(-1) != target | float) }}'';
                      }
                    ];
                    "then" = [
                      {
                        action = "climate.set_temperature";
                        continue_on_error = true;
                        target = {
                          entity_id = "{{ repeat.item.climate }}";
                        };
                        data = {
                          hvac_mode = "heat";
                          temperature = "{{ target | float }}";
                        };
                      }
                    ];
                  }
                ];
              };
            }
            {
              alias = "Poêle à granulés — ce que demande ce déclencheur";
              variables = {
                hm = "{{ now().strftime('%H:%M') }}";
                stove = ''
                  {% set t = trigger.id %} {% if t == 'stove-off' or t == 'stove-warm' or (t == 'stove-toggle' and is_state('binary_sensor.living_room_stove_is_maybe_burning', 'on') and is_state('switch.living_room_stove_switch', 'on')) or (t == 'slot' and hm == '22:45') or (t == 'mode' and away) or (t == 'house-empty' and away) %}off {% elif t == 'stove-on' or (t == 'stove-toggle' and not (is_state('binary_sensor.living_room_stove_is_maybe_burning', 'on') and is_state('switch.living_room_stove_switch', 'on'))) %}on
                  {% elif season and not away and not ground_idle and stove_start <= hm < '21:00'
                       and is_state('binary_sensor.global_home_is_occupied', 'on')
                       and (states('sensor.living_room_current_temperature') | float(none) if has_value('sensor.living_room_current_temperature') else states('sensor.veranda_temperature_sensor_temperature') | float(none)) | float(99) < 19
                       and (t == 'stove-morning'
                            or (t == 'mode' and not away)
                            or (t == 'season' and season)
                            or t == 'stove-cold'
                            or (t == 'presence' and trigger.entity_id in ['binary_sensor.global_home_is_occupied', 'binary_sensor.heating_ground_floor_idle']
                                and trigger.to_state.state == ('on' if trigger.entity_id == 'binary_sensor.global_home_is_occupied' else 'off'))) %}on
                  {% else %}keep{% endif %}'';
                stove_cooldown_ok = "{% set last = states('input_datetime.heating_last_stove_command') | as_datetime(none) %} {{ last is none or now() - last | as_local > timedelta(minutes=45) }}";
                stove_manual_off_ok = "{% set last = states('input_datetime.heating_last_stove_command') | as_datetime(none) %} {% set lit = states('sensor.heating_stove_last_start') | as_datetime(none) %} {{ trigger.id in ['stove-off', 'stove-toggle'] and last is not none and lit is not none and lit >= (last | as_local) - timedelta(minutes=1) }}";
              };
            }
            {
              alias = "Poêle à granulés — piloté par sa télécommande IR (la touche marche/arrêt demande un appui long : 15 répétitions, sans délai). La même touche bascule, elle n'est donc envoyée que quand binary_sensor.living_room_stove_is_maybe_burning (prise > 30 W dans les 10 dernières min) dit que le poêle est dans l'autre état, et au plus toutes les 45 min pour ne jamais rallumer un poêle encore en cours d'extinction. La prise n'est coupée qu'une fois le poêle éteint et refroidi (consommation de veille), jamais pendant qu'il brûle.";
              choose = [
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ stove | trim == 'off' }}";
                    }
                  ];
                  sequence = [
                    {
                      choose = [
                        {
                          alias = "Allumé -> extinction propre par la télécommande ; le déclencheur poêle au repos coupe la prise une fois refroidi";
                          conditions = [
                            {
                              condition = "state";
                              entity_id = "switch.living_room_stove_switch";
                              state = "on";
                            }
                            {
                              condition = "state";
                              entity_id = "binary_sensor.living_room_stove_is_maybe_burning";
                              state = "on";
                            }
                            {
                              condition = "template";
                              value_template = "{{ stove_cooldown_ok | bool or stove_manual_off_ok | bool }}";
                              alias = "Délai passé, ou extinction manuelle juste après un allumage";
                            }
                            {
                              alias = "Vraiment allumé, pas le pic d'environ 50 W d'une bascule de prise : la prise est stable depuis 10 min";
                              condition = "template";
                              value_template = "{{ now() - states.switch.living_room_stove_switch.last_changed > timedelta(minutes=10) }}";
                            }
                          ];
                          sequence = [
                            {
                              action = "remote.send_command";
                              target = {
                                entity_id = "remote.living_room_universal_remote";
                              };
                              data = {
                                device = "poele";
                                command = "power";
                                num_repeats = 15;
                                delay_secs = 0;
                              };
                            }
                            {
                              action = "input_datetime.set_datetime";
                              target = {
                                entity_id = "input_datetime.heating_last_stove_command";
                              };
                              data = {
                                datetime = "{{ now().strftime('%Y-%m-%d %H:%M:%S') }}";
                              };
                            }
                          ];
                        }
                        {
                          alias = "Déjà éteint et froid -> couper la veille tout de suite";
                          conditions = [
                            {
                              condition = "state";
                              entity_id = "switch.living_room_stove_switch";
                              state = "on";
                            }
                            {
                              condition = "state";
                              entity_id = "binary_sensor.living_room_stove_is_maybe_burning";
                              state = "off";
                            }
                          ];
                          sequence = [
                            {
                              action = "switch.turn_off";
                              target = {
                                entity_id = "switch.living_room_stove_switch";
                              };
                            }
                          ];
                        }
                        {
                          alias = "Allumé mais une commande a été envoyée il y a moins de 45 min (peut-être encore en extinction) -> me prévenir";
                          conditions = [
                            {
                              condition = "state";
                              entity_id = "binary_sensor.living_room_stove_is_maybe_burning";
                              state = "on";
                            }
                          ];
                          sequence = [
                            {
                              action = "notify.mobile_app_dafphone";
                              data = {
                                title = "Poêle pas éteint";
                                message = "Une commande a déjà été envoyée il y a moins de 45 min ; le poêle est peut-être encore en cycle d'extinction. Vérifie-le.";
                                data = {
                                  tag = "heating_stove";
                                  channel = "Chauffage";
                                  notification_icon = "mdi:fireplace-off";
                                  group = "Chauffage";
                                };
                              };
                            }
                          ];
                        }
                      ];
                    }
                  ];
                }
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ stove | trim == 'on' }}";
                    }
                  ];
                  sequence = [
                    {
                      "if" = [
                        {
                          condition = "state";
                          entity_id = "switch.living_room_stove_switch";
                          state = "off";
                        }
                      ];
                      "then" = [
                        {
                          action = "switch.turn_on";
                          target = {
                            entity_id = "switch.living_room_stove_switch";
                          };
                        }
                        {
                          alias = "Laisser l'électronique du poêle démarrer avant de lui parler";
                          delay = {
                            minutes = 3;
                          };
                        }
                      ];
                    }
                    {
                      "if" = [
                        {
                          alias = "Éteint = consommation de veille en ce moment (le max sur 10 min peut encore contenir le pic de mise sous tension)";
                          condition = "template";
                          value_template = ''
                            {{ states('sensor.living_room_stove_power') | float(0) < 30
                               and (is_state('binary_sensor.living_room_stove_is_maybe_burning', 'off')
                                    or (now() - states.switch.living_room_stove_switch.last_changed) < timedelta(minutes=10)) }}'';
                        }
                        {
                          condition = "template";
                          value_template = "{{ stove_cooldown_ok | bool }}";
                        }
                      ];
                      "then" = [
                        {
                          action = "remote.send_command";
                          target = {
                            entity_id = "remote.living_room_universal_remote";
                          };
                          data = {
                            device = "poele";
                            command = "power";
                            num_repeats = 15;
                            delay_secs = 0;
                          };
                        }
                        {
                          action = "input_datetime.set_datetime";
                          target = {
                            entity_id = "input_datetime.heating_last_stove_command";
                          };
                          data = {
                            datetime = "{{ now().strftime('%Y-%m-%d %H:%M:%S') }}";
                          };
                        }
                        {
                          alias = "L'allumage tire environ 320 W en une minute ou deux";
                          wait_template = "{{ states('sensor.living_room_stove_power') | float(0) > 100 }}";
                          timeout = {
                            minutes = 12;
                          };
                          continue_on_timeout = true;
                        }
                        {
                          "if" = [
                            {
                              condition = "template";
                              value_template = "{{ not wait.completed }}";
                            }
                          ];
                          "then" = [
                            {
                              alias = "Pas de poêle : lever le maintien du matin pour que la chaudière chauffe";
                              "if" = [
                                {
                                  condition = "template";
                                  value_template = "{{ state_attr('climate.sejour', 'preset_mode') == 'manual' and now().strftime('%H:%M') < stove_warmup_end }}";
                                }
                              ];
                              "then" = [
                                {
                                  action = "climate.set_preset_mode";
                                  continue_on_error = true;
                                  target = {
                                    entity_id = "climate.sejour";
                                  };
                                  data = {
                                    preset_mode = "schedule";
                                  };
                                }
                              ];
                            }
                            {
                              action = "notify.mobile_app_dafphone";
                              data = {
                                title = "Poêle pas démarré";
                                message = "La commande d'allumage a été envoyée mais le poêle ne consomme rien depuis 12 min. Vérifie le Broadlink (alignement) ou allume-le à la main.";
                                data = {
                                  tag = "heating_stove";
                                  channel = "Chauffage";
                                  notification_icon = "mdi:fireplace-off";
                                  group = "Chauffage";
                                };
                              };
                            }
                          ];
                        }
                      ];
                    }
                  ];
                }
              ];
            }
          ];
        }
      ];
      variables = {
        off_season_temp = 7;
        # Every valve in mode Absent (long absence, chosen by hand), the same
        # as the Netatmo away temperature. An empty house in Auto keeps each
        # room's eco target.
        away_temp = 12;
        absent = "{{ is_state('input_select.heating_mode', 'Absent') }}";
        inherit rooms;
        season = "{{ is_state('binary_sensor.global_is_cold_season', 'on') }}";
        # Only the desk is in use and the ground floor has been empty for
        # 30 min (./desk_presence.nix): the ground-floor rooms (ground_floor in
        # the room table) drop to eco and the stove is not started; a stove
        # already burning is left to its warm/22:45 rules. Back downstairs,
        # they return to the table and the stove may start.
        ground_idle = "{{ is_state('binary_sensor.heating_ground_floor_idle', 'on') }}";
        # Mode Absent, or nobody home for 1 h (dafbox stays `home` all day, so
        # an empty house still got heated). The hour comes from the recorder: a
        # state's last_changed restarts at every HA restart.
        # Retour imminent overrides both and heats every room as if occupied.
        returning = "{{ is_state('input_select.heating_mode', 'Retour imminent') }}";
        away = ''
          {{ not is_state('input_select.heating_mode', 'Retour imminent')
             and (is_state('input_select.heating_mode', 'Absent')
                  or (is_state('binary_sensor.global_home_is_occupied', 'off')
                      and states('sensor.heating_home_occupied_last_hour') | float(1) < 0.02)) }}'';
        stove_start = "${stoveStart}{{ start }}";
        # The stove heats the living room alone for its first hour: the
        # morning hold keeps Netatmo (so the boiler) at 16 °C until then.
        # Keys render sorted, so this one may use stove_start and wake may
        # use both.
        stove_warmup_end = "{{ (today_at(stove_start) + timedelta(hours=1)).strftime('%H:%M') }}";
        # Morning comfort starts at the stove start (alarm − 1 h), never
        # before input_datetime.early_morning.
        wake = "{{ [states('input_datetime.early_morning')[:5], stove_start] | max }}";
      };
      mode = "queued";
      max = 10;
      trace = {
        stored_traces = 50;
      };
    }
  ];
}
