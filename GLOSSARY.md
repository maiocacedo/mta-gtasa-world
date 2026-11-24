# GTA:SA Open World Coop (MTA:SA 1.6)

Cooperative GTA:SA sandbox server with living traffic, reactive pedestrians, shared interiors, and tactical police pursuits.

## Police Pursuit & Navigation

**Active Pursuit**:
Pursuit phase in which at least one police unit has confirmed visual, proximity, or audio detection of a wanted player.
_Avoid_: chase, red alert, visible

**Search**:
Pursuit phase entered after police lose sight of a wanted player, where units sweep the Search Zone anchored on the Last Known Position.
_Avoid_: search_investigate, yellow alert

**Cooldown**:
Pursuit phase entered once the wanted player leaves the Search Zone unseen or the Search sweep expires, counting down with zero new police spawns until all stars clear at once.
_Avoid_: evading, star decay

**Last Known Position (LKP)**:
The most recent confirmed coordinates and travel velocity where police detected a wanted player or a witnessed crime occurred.
_Avoid_: last seen, ghost position

**Search Zone**:
Circular area centered on a wanted player's Last Known Position that bounds Search-phase patrols and edge reinforcements.
_Avoid_: search ring, LKP radius

**Driveable LOS**:
Unobstructed vehicle-width corridor with bounded elevation difference between a police vehicle and its target, allowing direct pursuit without road waypoints.
_Avoid_: visual LOS, line of sight

**Pursuer**:
Police unit assigned to direct close-range pursuit, PIT maneuvers, or ramming against a vehicle target (or tactical stop-and-dismount against an on-foot target, except Rhino).
_Avoid_: chaser, rammer

**Interceptor**:
Police unit assigned to route ahead of a wanted player's travel vector via parallel roads to cut off escape intersections.
_Avoid_: flanker, blocker

**Searcher**:
Police unit sweeping unvisited road nodes distributed across a player's Search Zone.
_Avoid_: patroller

**Vehicle Swap Stealth**:
Reduced police visual detection range granted to a wanted player who switches vehicles outside police sight, lasting until close recognition or a new crime.
_Avoid_: disguise, car swap
