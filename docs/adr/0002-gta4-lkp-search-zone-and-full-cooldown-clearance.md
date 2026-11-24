# GTA IV LKP Search Zone and Full Cooldown Clearance

Status: accepted

Player-centered evasion spawns and 1-star-at-a-time decay created unfair police pop-ins after escaping the city, conflicted with `DESPAWN_RADIUS = 190`, and kept high-star chases lingering for minutes after breaking contact. We decided to split pursuit into per-player `ACTIVE_PURSUIT`, `SEARCH` (anchored on a circular LKP Search Zone with distributed node sweeping and edge-only spawns), and `COOLDOWN` (zero new police spawns, `340 m` despawn hysteresis, and full `N★ → 0★` clearance upon completion), while preserving coop vehicle accomplice rules.

## Considered Options

- **Keep gradual 1-by-1 star decay with wider player-centered evasion ring:** rejected because players fleeing into rural areas still encounter magically spawned cruisers ahead of them and wait through repeated star-drop timers.
- **Cluster-wide shared Search Zone:** rejected because one wanted coop player fighting in the city would block a partner who already escaped from entering `COOLDOWN`.

## Consequences

- Breaking sight and exiting the Search Zone (or outlasting the Search sweep timeout hidden inside it) reliably rewards tactical evasion.
- Rising stars grant a brief arrival grace window (`~10 s`) in `ACTIVE_PURSUIT` so initial waves spawning at `90–170 m` can reach the `75 m` perception range before transitioning to `SEARCH`.
- Witnessed new crimes refresh the player's LKP so incoming waves do not route to stale coordinates.
