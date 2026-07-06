extends Node

## Autoload: alterna il turno tra giocatore e nemico. Il turno nemico si
## chiude quando le entita' nemiche (il raptor) segnalano di aver finito
## la propria azione tramite end_enemy_turn().

enum State { PLAYER_TURN, ENEMY_TURN }

signal turn_changed(state: State)

var current_state: State = State.PLAYER_TURN
var game_over := false

func end_player_turn() -> void:
	if game_over or current_state != State.PLAYER_TURN:
		return
	_set_state(State.ENEMY_TURN)

func end_enemy_turn() -> void:
	if game_over or current_state != State.ENEMY_TURN:
		return
	_set_state(State.PLAYER_TURN)

## Ferma la partita (vittoria o game over): nessun altro turno verra' piu'
## avviato ne' il player potra' piu' muoversi.
func trigger_game_over() -> void:
	game_over = true

## Da chiamare a inizio partita (anche dopo "Riprova"): essendo un autoload,
## altrimenti manterrebbe lo stato della partita precedente dopo un reload
## della scena.
func reset() -> void:
	game_over = false
	current_state = State.PLAYER_TURN

func _set_state(state: State) -> void:
	current_state = state
	turn_changed.emit(state)
