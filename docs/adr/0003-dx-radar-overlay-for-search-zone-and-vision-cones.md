# DX Radar Overlay for Search Zone and Vision Cones

Status: accepted

MTA:SA 1.6's native `createRadarArea` renders only axis-aligned rectangles and cannot draw circular Search Zones or rotating unit FOV cones. We decided to render flashing police vehicle blips via client-side `createBlipAttachedTo` (up to `250 m`) and draw the circular Search Zone plus toggleable FOV vision cones (`police_radar_cones`, default `true`) via DX anchored to `getPlayerHudComponentProperty("radar", ...)` with circular clipping, mirrored onto the custom `M` map (`c_map_gps.lua`).

## Considered Options

- **`createRadarArea` rectangle only:** rejected because rectangular areas misrepresent the circular Search Zone boundary and cannot show vision cones.
- **Full custom HUD radar replacement:** rejected because replacing the native GTA:SA radar adds high maintenance scope unrelated to police AI.

## Consequences

- Native GTA:SA radar stays intact while gaining true circular Search Zones and testable FOV cones without global server-side blip element pressure.
- Overlay projection must respect radar rotation, screen aspect ratio, and fallback bounds when `getPlayerHudComponentProperty` is unavailable (e.g., unit test harness).
