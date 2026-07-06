class_name Raptor
extends Unit

## Raptor con IA a stati finiti:
## - IDLE: fermo, non sa dove sia il player.
## - INVESTIGATE: si dirige verso l'ultimo rumore sentito (o l'ultima
##   posizione nota del player), poi torna IDLE se non trova nulla.
## - CHASE: vede il player e lo insegue direttamente.

enum State { IDLE, INVESTIGATE, CHASE }

## Emesso quando l'allerta sale (IDLE->INVESTIGATE/CHASE o INVESTIGATE->
## CHASE), non ad ogni rumore: usato da main.gd per il flash a schermo.
signal alerted

## Stessa logica blu/giallo del player, ma il raptor e' piu' veloce. Ha una
## sola azione di movimento per turno (fino al giallo), niente risparmio
## azioni come il player.
const MOVE_RANGE_BLUE := 7.0
const MOVE_RANGE_YELLOW := 14.0

const SIGHT_RANGE := 12

const COLOR_IDLE := Color(0.45, 0.15, 0.15)
const COLOR_INVESTIGATE := Color(0.85, 0.55, 0.15)
const COLOR_CHASE := Color(0.95, 0.1, 0.1)

var _grid: Grid
var _player: Player
var _state: State = State.IDLE
var _investigate_target := Vector2i.ZERO
var _has_investigate_target := false

## Costo dell'ultimo movimento fatto (0 se non si e' mosso). Usato per
## sapere se gli resta un'azione per azzannare: una corsa nel giallo per
## avvicinarsi non lascia il tempo per mordere.
var _last_move_cost := 0.0

## Vero se il player lo ha sconfitto in combattimento (main.gd). Da quel
## momento non fa piu' nulla nel proprio turno, ne' reagisce a vista/rumore.
var defeated := false

@onready var _sight_line: Line2D = $SightLine
@onready var _move_label: Label = $MoveLabel
@onready var _shape: Polygon2D = $Shape

func setup(grid: Grid, start_cell: Vector2i, player: Player) -> void:
	_grid = grid
	_player = player
	place_at(start_cell, grid)
	_update_state_visuals()
	NoiseSystem.noise_emitted.connect(_on_noise_emitted)
	TurnManager.turn_changed.connect(_on_turn_changed)

func _process(_delta: float) -> void:
	if defeated:
		return
	_update_sight_line()

## Debug visivo della linea di vista: verde se il raptor vede il player,
## rossa se la vista e' bloccata o fuori range.
func _update_sight_line() -> void:
	if _player == null or _sight_line == null:
		return
	_sight_line.points = PackedVector2Array([Vector2.ZERO, to_local(_player.global_position)])
	var sees := _grid.has_line_of_sight(grid_position, _player.grid_position, SIGHT_RANGE)
	_sight_line.default_color = Color(0.2, 0.9, 0.3, 0.8) if sees else Color(0.9, 0.2, 0.2, 0.5)

## Chiamata da main.gd quando il player lo sconfigge in combattimento: non
## e' una vittoria automatica (bisogna comunque raggiungere l'uscita), ma
## rimuove la minaccia per il resto della partita.
func defeat() -> void:
	defeated = true
	visible = false
	_sight_line.visible = false

## Un rumore aggiorna/avvia l'investigazione, a meno che il raptor non stia
## gia' inseguendo a vista (che ha sempre la priorita') o sia stato sconfitto.
func _on_noise_emitted(position: Vector2i, radius: int) -> void:
	if defeated or _state == State.CHASE:
		return
	var distance := Vector2(position - grid_position).length()
	if distance > radius:
		return # troppo lontano per sentirlo
	_investigate_target = position
	_has_investigate_target = true
	_set_state(State.INVESTIGATE)

func _on_turn_changed(state: TurnManager.State) -> void:
	if state == TurnManager.State.ENEMY_TURN:
		_take_turn()

func _take_turn() -> void:
	if defeated:
		TurnManager.end_enemy_turn()
		return
	_last_move_cost = 0.0
	_evaluate_state()
	match _state:
		State.CHASE:
			await _do_chase()
		State.INVESTIGATE:
			await _do_investigate()
		State.IDLE:
			pass
	TurnManager.end_enemy_turn()

## Vero se il raptor puo' azzannare: o non si e' mosso, o il suo ultimo
## movimento e' stato entro il budget blu (gli resta l'azione per farlo).
## Una corsa nel giallo per avvicinarsi consuma tutto il turno.
func has_action_remaining() -> bool:
	return _last_move_cost <= MOVE_RANGE_BLUE

## Vedere il player vince sempre su qualsiasi altro stato; perderlo mentre
## lo si insegue fa scattare l'investigazione sulla sua ultima posizione nota.
func _evaluate_state() -> void:
	if _grid.has_line_of_sight(grid_position, _player.grid_position, SIGHT_RANGE):
		_set_state(State.CHASE)
	elif _state == State.CHASE:
		_investigate_target = _player.grid_position
		_has_investigate_target = true
		_set_state(State.INVESTIGATE)

func _do_chase() -> void:
	var target := _grid.find_nearest_walkable(_player.grid_position)
	await _move_toward(target)

func _do_investigate() -> void:
	if not _has_investigate_target:
		_set_state(State.IDLE)
		return
	var target := _grid.find_nearest_walkable(_investigate_target)
	if grid_position != target:
		await _move_toward(target)
	if grid_position == target:
		_has_investigate_target = false
		_set_state(State.IDLE)

## Si muove verso "target" spendendo al massimo il budget di un turno; il
## percorso completo puo' essere piu' lungo di quanto si riesca a percorrere
## in un turno solo, quindi viene troncato a quanto e' affrontabile ora.
func _move_toward(target: Vector2i) -> void:
	if target == grid_position:
		return
	var path := _grid.find_path(grid_position, target)
	if path.is_empty():
		return
	var reachable := _grid.compute_reachable(grid_position, MOVE_RANGE_YELLOW, Grid.UnitKind.RAPTOR)
	var trimmed := _trim_path_to_budget(path, reachable)
	if not trimmed.is_empty():
		var last_cell: Vector2i = trimmed[trimmed.size() - 1]
		_last_move_cost = reachable[last_cell]
		SoundSystem.play_move()
		await follow_path(trimmed, _grid)

func _trim_path_to_budget(path: Array, reachable: Dictionary) -> Array:
	var trimmed: Array = []
	for cell: Vector2i in path:
		if not reachable.has(cell):
			break
		trimmed.append(cell)
	return trimmed

func _set_state(new_state: State) -> void:
	if new_state == _state:
		return
	if _alert_level(new_state) > _alert_level(_state):
		alerted.emit()
	_state = new_state
	_update_state_visuals()

func _alert_level(state: State) -> int:
	match state:
		State.INVESTIGATE:
			return 1
		State.CHASE:
			return 2
	return 0

func _update_state_visuals() -> void:
	match _state:
		State.IDLE:
			_shape.color = COLOR_IDLE
			_move_label.text = ""
		State.INVESTIGATE:
			_shape.color = COLOR_INVESTIGATE
			_move_label.text = "?"
		State.CHASE:
			_shape.color = COLOR_CHASE
			_move_label.text = "!"
