extends Node

## Autoload: bus di eventi rumore. Ogni volta che un'unita' entra in una
## cella muovendosi, emette qui un evento con posizione e raggio (dipende
## dal terreno). Il raptor (step 7) l'ascoltera' per decidere se investigare.

signal noise_emitted(position: Vector2i, radius: int)

func emit_noise(position: Vector2i, radius: int) -> void:
	if radius <= 0:
		return
	noise_emitted.emit(position, radius)
