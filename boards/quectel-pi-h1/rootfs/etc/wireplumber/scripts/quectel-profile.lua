-- WirePlumber policy for Quectel Pi H1 analog profile selection.
-- Headphone Jack drives Headphones vs Line Out; HDMI/DP stay in both profiles.

cutils = require ("common-utils")
log = Log.open_topic ("s-quectel-profile")

local hp_route_state = {}
local pending_profile_override = {}

local function device_key (device)
  return device.properties ["object.id"] or device.properties ["device.name"]
end

local function headphones_available (device)
  for p in device:iterate_params ("EnumRoute") do
    local route = cutils.parseParam (p, "EnumRoute")
    if route and route.name == "[Out] Headphones" then
      return route.available
    end
  end
  return nil
end

SimpleEventHook {
  name = "device/quectel-select-profile-on-route",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "device-params-changed" },
      Constraint { "event.subject.param-id", "=", "EnumRoute" },
    },
  },
  execute = function (event)
    local device = event:get_subject ()
    if device.properties ["device.name"] ~= "alsa_card.platform-sound" then
      return
    end
    local key = device_key (device)
    local hp_available = headphones_available (device)
    local state = hp_route_state [key]
    if state and state.available == hp_available then
      return
    end
    hp_route_state [key] = { available = hp_available }
    pending_profile_override [key] = true
    local source = event:get_source ()
    source:call ("push-event", "select-profile", device, nil)
  end
}:register ()

SimpleEventHook {
  name = "device/quectel-select-profile",
  after = { "device/find-best-profile" },
  before = { "device/apply-profile" },
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "select-profile" },
    },
  },
  execute = function (event)
    local device = event:get_subject ()
    if device.properties ["device.name"] ~= "alsa_card.platform-sound" then
      return
    end

    local key = device_key (device)
    if not pending_profile_override [key] then
      return
    end
    pending_profile_override [key] = nil

    local hp_available = headphones_available (device)

    local want = hp_available == "yes" and "Headphones" or "Line Out"
    for p in device:iterate_params ("EnumProfile") do
      local profile = cutils.parseParam (p, "EnumProfile")
      if profile and profile.name:find (want, 1, true) and
          profile.available ~= "no" then
        event:set_data ("selected-profile", profile)
        log:info (device, string.format (
            "Selecting profile '%s' (%d) for Headphones available=%s",
            profile.name, profile.index, tostring (hp_available)))
        return
      end
    end
  end
}:register ()
