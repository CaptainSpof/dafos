# Takes the cycle length announced from dafphone.
#
# The plug cannot tell the programmes apart at the start (see
# appliance_programs.nix), so the progress Live Update sent by
# Household · Appliances (UI automation) carries `DURATION_<id>_<minutes>`
# preset buttons and a `DURATION_<id>_REPLY` text input until a length is
# announced; the presets live in that automation's `appliances` variable.
# The answer goes into input_number.<id>_declared_duration, which
# Household · Appliance Programmes uses as the expected length of the running
# cycle (Live Update, rings, Divoom). It is reset at each start and end.
#
# An unreadable reply gets a short notice under its own tag
# (appliance_duration_<id>): Household · Appliances owns appliance_<key>.
{ lib }:

let
  appliances = [
    {
      id = "laundry_washing_machine";
      name = "Lave-linge";
      icon = "mdi:washing-machine";
    }
    {
      id = "laundry_dryer";
      name = "Sèche-linge";
      icon = "mdi:tumble-dryer";
    }
    {
      id = "kitchen_dishwasher";
      name = "Lave-vaisselle";
      icon = "mdi:dishwasher";
    }
  ];

  active = a: "binary_sensor.${a.id}_active";
  declared = a: "input_number.${a.id}_declared_duration";
  expected = a: "input_number.${a.id}_expected_duration";
  tag = a: "appliance_duration_${a.id}";
  prefix = a: "DURATION_${a.id}_";

  timeout = 300;

  # Jinja: minutes from free text ("90", "1h30", "1 h", "1.5h", "2h 05"), 0 when
  # not understood
  parse = ''
    {% set t = (text | default("")) | lower | replace(',', '.') | trim %}
    {% set hm = t | regex_findall_index('^(\\d+)\\s*h\\s*(\\d+)?\\s*(?:min|m)?$', 0) if t | regex_match('^\\d+\\s*h\\s*(\\d+)?\\s*(?:min|m)?$') else none %}
    {% if hm %}
      {% set minutes = hm[0] | int * 60 + (hm[1] | int(0)) %}
    {% elif t | regex_match('^\\d+\\.\\d+\\s*h$') %}
      {% set minutes = ((t | regex_replace('\\s*h$', "") | float) * 60) | round(0) | int %}
    {% elif t | regex_match('^\\d+\\s*(?:min|m)?$') %}
      {% set minutes = t | regex_replace('\\D', "") | int %}
    {% else %}
      {% set minutes = 0 %}
    {% endif %}
  '';

  invalid = a: {
    action = "notify.mobile_app_dafphone";
    data = {
      title = "${a.name} : durée non comprise";
      message = "« {{ text | trim }} » n'est pas une durée valide (90, 1h30…). Réessaie depuis la notification de suivi.";
      data = {
        tag = tag a;
        group = "Tâches";
        notification_icon = a.icon;
        inherit timeout;
      };
    };
  };

  clear = a: {
    action = "notify.mobile_app_dafphone";
    data = {
      message = "clear_notification";
      data.tag = tag a;
    };
  };
in
{
  input_number = lib.listToAttrs (
    map (a: {
      name = "${a.id}_declared_duration";
      value = {
        name = "${a.name} · Durée annoncée";
        inherit (a) icon;
        min = 0;
        max = 480;
        step = 1;
        mode = "box";
        unit_of_measurement = "min";
        # 0 = no answer for the running cycle; no `initial`, restarts keep it.
      };
    }) appliances
  );

  automations = [
    {
      id = "dafos_household_appliance_duration";
      alias = "Household · Appliance Duration";
      description = "Reçoit la durée du cycle (lave-linge, sèche-linge, lave-vaisselle) choisie depuis la notification de suivi sur dafphone (bouton ou texte libre) et en fait la durée attendue du cycle. Géré dans Nix (modules/nixos/services/home-assistant/appliance_duration.nix).";
      mode = "queued";
      triggers =
        (map (a: {
          trigger = "state";
          entity_id = active a;
          from = "off";
          to = "on";
          id = "start-${a.id}";
        }) appliances)
        ++ (map (a: {
          trigger = "state";
          entity_id = active a;
          from = "on";
          to = "off";
          id = "end-${a.id}";
        }) appliances)
        ++ [
          {
            trigger = "event";
            event_type = "mobile_app_notification_action";
            id = "answer";
          }
        ];
      actions = [
        {
          choose =
            (map (a: {
              alias = "${a.name} : cycle démarré, oublier la durée annoncée";
              conditions = [
                {
                  condition = "trigger";
                  id = "start-${a.id}";
                }
              ];
              sequence = [
                {
                  action = "input_number.set_value";
                  target.entity_id = declared a;
                  data.value = 0;
                }
              ];
            }) appliances)
            ++ (map (a: {
              alias = "${a.name} : cycle terminé, effacer l'avis et la durée annoncée";
              conditions = [
                {
                  condition = "trigger";
                  id = "end-${a.id}";
                }
              ];
              sequence = [
                (clear a)
                {
                  action = "input_number.set_value";
                  target.entity_id = declared a;
                  data.value = 0;
                }
              ];
            }) appliances)
            ++ (map (a: {
              alias = "${a.name} : réponse reçue";
              conditions = [
                {
                  condition = "template";
                  value_template = "{{ (trigger.event.data.action | string).startswith('${prefix a}') }}";
                }
                {
                  alias = "Le cycle tourne encore";
                  condition = "state";
                  entity_id = active a;
                  state = "on";
                }
              ];
              sequence = [
                {
                  variables.text = ''
                    {% set act = trigger.event.data.action | string %}
                    {{ trigger.event.data.reply_text | default("") if act.endswith('_REPLY') else act.split('_')[-1] }}
                  '';
                }
                {
                  variables.minutes = "${parse}{{ minutes }}";
                }
                {
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ 10 <= minutes | int(0) <= 480 }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "input_number.set_value";
                      target.entity_id = [
                        (declared a)
                        (expected a)
                      ];
                      data.value = "{{ minutes | int }}";
                    }
                    (clear a)
                  ];
                  "else" = [
                    (invalid a)
                  ];
                }
              ];
            }) appliances);
        }
      ];
    }
  ];
}
