class_name Player
extends Unit

## Player: movimento a singola cella con le frecce direzionali (assi della
## griglia, non dello schermo) o via click-to-move con pathfinding.
## Un movimento alla volta; il tasto/click viene ignorato finche'
## l'animazione precedente non e' finita.

## Punti movimento per manovra (blu, resta un'altra azione) e per
## sprint (giallo, limite massimo raggiungibile), stile XCOM.
const MOVE_RANGE_BLUE := 5.0
const MOVE_RANGE_YELLOW := 10.0

## Raggio della linea di vista (in celle). Non ancora usato da una vera
## meccanica di gioco: predisposto per fog-of-war o rilevamento futuri.
const SIGHT_RANGE := 15

## Azioni di movimento per turno: un movimento entro il blu ne consuma una
## sola (ne resta un'altra, spendibile fino al giallo); un movimento nel
## giallo le consuma entrambe e chiude il movimento per il turno.
const ACTIONS_PER_TURN := 2

var _grid: Grid
var _moving := false
var _moves_remaining := ACTIONS_PER_TURN
var _last_hover_cell := Vector2i(-1, -1)
var _panning := false

@onready var _move_label: Label = $MoveLabel

func setup(grid: Grid, start_cell: Vector2i) -> void:
	_grid = grid
	place_at(start_cell, grid)
	TurnManager.turn_changed.connect(_on_turn_changed)
	_update_range_display()

func _on_turn_changed(state: TurnManager.State) -> void:
	if state == TurnManager.State.PLAYER_TURN:
		_moves_remaining = ACTIONS_PER_TURN
		_update_range_display()
	else:
		_grid.clear_movement_range()
		_clear_hover_preview()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_update_hover_preview()
		return

	if _moving or _grid == null or _moves_remaining <= 0 or TurnManager.game_over:
		return
	if TurnManager.current_state != TurnManager.State.PLAYER_TURN:
		return

	var dir := Vector2i.ZERO
	if Input.is_action_just_pressed("ui_up"):
		dir = Vector2i(0, -1)
	elif Input.is_action_just_pressed("ui_down"):
		dir = Vector2i(0, 1)
	elif Input.is_action_just_pressed("ui_left"):
		dir = Vector2i(-1, 0)
	elif Input.is_action_just_pressed("ui_right"):
		dir = Vector2i(1, 0)

	if dir != Vector2i.ZERO:
		_try_move(dir)

## Chiamata da main.gd mentre si trascina la camera: sopprime l'anteprima
## rumore, che altrimenti sfarfallerebbe seguendo il mouse durante il pan.
func set_panning(active: bool) -> void:
	_panning = active
	if active:
		_clear_hover_preview()

## Anteprima del rumore (cerchi sovrapposti, uno per cella) che verrebbe
## generato spostandosi fino alla cella sotto il mouse, ricalcolata solo
## quando la cella cambia per non rifare il Dijkstra ad ogni pixel.
func _update_hover_preview() -> void:
	if _grid == null:
		return
	if _panning or _moving or _moves_remaining <= 0 or TurnManager.game_over or TurnManager.current_state != TurnManager.State.PLAYER_TURN:
		_clear_hover_preview()
		return

	var target := _grid.world_to_cell(_grid.to_local(get_global_mouse_position()))
	if target == _last_hover_cell:
		return
	_last_hover_cell = target

	if target == grid_position or not _grid.is_walkable(target):
		_grid.clear_noise_preview()
		return
	var reachable := _grid.compute_reachable(grid_position, _current_move_budget(), Grid.UnitKind.HUMAN)
	if not reachable.has(target):
		_grid.clear_noise_preview()
		return
	var path := _grid.find_path(grid_position, target)
	_grid.show_noise_preview(path)

func _clear_hover_preview() -> void:
	_last_hover_cell = Vector2i(-1, -1)
	if _grid:
		_grid.clear_noise_preview()

func _try_move(dir: Vector2i) -> void:
	var target := grid_position + dir
	if not _grid.is_walkable(target):
		return
	var cost := _grid.get_move_cost(target, Grid.UnitKind.HUMAN)
	if cost > _current_move_budget():
		return
	_moving = true
	_clear_hover_preview()
	SoundSystem.play_move()
	var tween := move_to(target, _grid)
	await tween.finished
	_moving = false
	_consume_move(cost)
	_update_range_display()

## Chiamata da main.gd quando un click sinistro (non un trascinamento) va
## interpretato come comando di movimento verso la cella sotto il mouse.
func handle_click() -> void:
	if _moving or _grid == null or _moves_remaining <= 0 or TurnManager.game_over:
		return
	if TurnManager.current_state != TurnManager.State.PLAYER_TURN:
		return
	var target := _grid.world_to_cell(_grid.to_local(get_global_mouse_position()))
	if target == grid_position or not _grid.is_walkable(target):
		return
	var reachable := _grid.compute_reachable(grid_position, _current_move_budget(), Grid.UnitKind.HUMAN)
	if not reachable.has(target):
		return # fuori dal range residuo per questo turno
	var cost: float = reachable[target]
	var path := _grid.find_path(grid_position, target)
	if path.is_empty():
		return
	_follow_path(path, cost)

func _follow_path(path: Array, total_cost: float) -> void:
	_moving = true
	_clear_hover_preview()
	SoundSystem.play_move()
	await follow_path(path, _grid)
	_moving = false
	_consume_move(total_cost)
	_update_range_display()

## Un movimento il cui costo supera il budget blu (una "corsa" nel giallo)
## consuma tutte le azioni residue; altrimenti ne consuma solo una. Se non
## restano piu' azioni, il turno finisce automaticamente.
func _consume_move(cost: float) -> void:
	if cost > MOVE_RANGE_BLUE:
		_moves_remaining = 0
	else:
		_moves_remaining = max(_moves_remaining - 1, 0)
	if _moves_remaining <= 0:
		TurnManager.end_player_turn()

## Budget massimo spendibile nella prossima mossa: con entrambe le azioni
## disponibili e' il giallo pieno (eventuale corsa); con una sola azione
## residua si restringe al blu, perche' non c'e' piu' una seconda azione da
## risparmiare.
func _current_move_budget() -> float:
	if _moves_remaining >= ACTIONS_PER_TURN:
		return MOVE_RANGE_YELLOW
	elif _moves_remaining == 1:
		return MOVE_RANGE_BLUE
	return 0.0

func _update_range_display() -> void:
	_move_label.text = str(int(_current_move_budget()))
	if _moves_remaining <= 0:
		_grid.clear_movement_range()
		return
	var budget := _current_move_budget()
	var reachable := _grid.compute_reachable(grid_position, budget, Grid.UnitKind.HUMAN)
	if _moves_remaining >= ACTIONS_PER_TURN:
		_grid.show_movement_range(reachable, MOVE_RANGE_BLUE, MOVE_RANGE_YELLOW)
	else:
		_grid.show_movement_range(reachable, 0.0, budget) # tutto giallo: ultima azione
