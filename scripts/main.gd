extends Node2D

@onready var _grid: Grid = $Grid
@onready var _camera: Camera2D = $Camera2D
@onready var _player: Player = $Player
@onready var _raptor: Raptor = $Raptor
@onready var _exit: Node2D = $Exit
@onready var _turn_label: Label = $UI/TurnLabel
@onready var _end_turn_button: Button = $UI/EndTurnButton
@onready var _attack_button: Button = $UI/AttackButton
@onready var _flash_overlay: ColorRect = $UI/FlashOverlay
@onready var _result_label: Label = $UI/ResultLabel
@onready var _retry_button: Button = $UI/RetryButton

const DRAG_THRESHOLD := 6.0
const ATTACK_HIT_CHANCE := 0.6

## Livelli di zoom discreti: indice 2 e' il default (0.6, quello usato finora),
## 0-1 sono due passi piu' indietro (si vede piu' mappa), 3 e' un passo piu'
## avanti (si vede meno mappa, tile piu' grandi). Passo di ×1.25 per livello.
const ZOOM_LEVELS: Array[float] = [0.384, 0.48, 0.6, 0.75]
const DEFAULT_ZOOM_INDEX := 2

var _exit_cell: Vector2i
var _zoom_index := DEFAULT_ZOOM_INDEX
var _mouse_down := false
var _is_dragging := false
var _drag_start_mouse := Vector2.ZERO
var _drag_start_camera := Vector2.ZERO

func _ready() -> void:
	TurnManager.reset()

	_camera.zoom = Vector2.ONE * ZOOM_LEVELS[_zoom_index]
	_camera.make_current()

	_exit_cell = _carve_exit_room()
	_exit.position = _grid.cell_to_world(_exit_cell)

	var player_start := _grid.find_nearest_walkable(Vector2i(2, 2))
	_player.setup(_grid, player_start)
	_camera.position = _player.global_position

	var raptor_start := _grid.find_random_terrain_cell(Grid.Terrain.DENSE_VEG)
	if raptor_start == Vector2i(-1, -1):
		raptor_start = _grid.find_nearest_walkable(Vector2i(GridConfig.WIDTH - 3, GridConfig.HEIGHT - 3))
	_raptor.setup(_grid, raptor_start, _player)

	_end_turn_button.pressed.connect(TurnManager.end_player_turn)
	_attack_button.pressed.connect(_on_attack_pressed)
	_retry_button.pressed.connect(_on_retry_pressed)
	TurnManager.turn_changed.connect(_on_turn_changed)
	_on_turn_changed(TurnManager.current_state)

	NoiseSystem.noise_emitted.connect(_on_noise_emitted)
	_raptor.alerted.connect(_flash_screen)
	_raptor.alerted.connect(func(): SoundSystem.play_alert())

	_player.moved.connect(_on_player_moved)
	_raptor.moved.connect(_on_raptor_moved)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_F11:
		var window := get_window()
		if window.mode == Window.MODE_FULLSCREEN:
			window.mode = Window.MODE_WINDOWED
		else:
			window.mode = Window.MODE_FULLSCREEN
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_set_zoom_index(_zoom_index + 1)
			return
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_set_zoom_index(_zoom_index - 1)
			return
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			_mouse_down = true
			_is_dragging = false
			_drag_start_mouse = mb.position
			_drag_start_camera = _camera.position
		else:
			_mouse_down = false
			if not _is_dragging:
				_player.handle_click()
			_is_dragging = false
			_player.set_panning(false)
		return

	if event is InputEventMouseMotion and _mouse_down:
		var mm := event as InputEventMouseMotion
		var screen_delta := mm.position - _drag_start_mouse
		if not _is_dragging and screen_delta.length() > DRAG_THRESHOLD:
			_is_dragging = true
			_player.set_panning(true)
		if _is_dragging:
			_camera.position = _drag_start_camera - screen_delta / _camera.zoom

func _set_zoom_index(index: int) -> void:
	_zoom_index = clampi(index, 0, ZOOM_LEVELS.size() - 1)
	_camera.zoom = Vector2.ONE * ZOOM_LEVELS[_zoom_index]

## Scolpisce la stanza fissa dell'uscita in basso al centro (lontana dallo
## spawn del player, in alto a sinistra, per costringere ad attraversare
## piu' mappa invece di scendere lungo lo stesso bordo):
##   x p x
##   x A x
##   x x x
## dove x = ostacolo alto, p = porta (ostacolo basso), A = terreno arido
## (anche la cella dell'uscita vera e propria). Ritorna la cella A.
func _carve_exit_room() -> Vector2i:
	var origin := Vector2i(GridConfig.WIDTH / 2 - 1, GridConfig.HEIGHT - 5)
	var layout := [
		[Grid.Terrain.HIGH_OBSTACLES, Grid.Terrain.LOW_OBSTACLES, Grid.Terrain.HIGH_OBSTACLES],
		[Grid.Terrain.HIGH_OBSTACLES, Grid.Terrain.BARREN, Grid.Terrain.HIGH_OBSTACLES],
		[Grid.Terrain.HIGH_OBSTACLES, Grid.Terrain.HIGH_OBSTACLES, Grid.Terrain.HIGH_OBSTACLES],
	]
	for dy in range(3):
		for dx in range(3):
			_grid.set_terrain(origin + Vector2i(dx, dy), layout[dy][dx])

	# Garantisce che la cella davanti alla porta sia sempre libera, altrimenti
	# la generazione procedurale potrebbe per caso rendere l'uscita irraggiungibile.
	var approach := origin + Vector2i(1, -1)
	if not _grid.is_walkable(approach):
		_grid.set_terrain(approach, Grid.Terrain.BARREN)

	return origin + Vector2i(1, 1)

func _on_turn_changed(state: TurnManager.State) -> void:
	var is_player_turn := state == TurnManager.State.PLAYER_TURN
	_turn_label.text = "Turno: Giocatore" if is_player_turn else "Turno: Nemico"
	_end_turn_button.disabled = not is_player_turn or TurnManager.game_over
	_update_attack_button()

func _on_noise_emitted(position: Vector2i, radius: int) -> void:
	_grid.show_noise_marker(position, radius)

## Lampeggio a schermo intero: il raptor e' appena passato a un livello di
## allerta piu' alto (ha sentito un rumore o visto il player).
func _flash_screen() -> void:
	_flash_overlay.color.a = 0.5
	var tween := create_tween()
	tween.tween_property(_flash_overlay, "color:a", 0.0, 0.3)

func _on_player_moved(_from: Vector2i, to: Vector2i) -> void:
	_camera.position = _grid.cell_to_world(to)
	_update_attack_button()
	if TurnManager.game_over:
		return
	if to == _exit_cell:
		_trigger_win()
		return
	_check_capture()

func _on_raptor_moved(_from: Vector2i, _to: Vector2i) -> void:
	_update_attack_button()
	if TurnManager.game_over:
		return
	_check_capture()

## Il raptor "prende" il player quando gli finisce adiacente (anche in
## diagonale, dato che non possono mai stare sulla stessa cella) E gli resta
## un'azione per azzannare: se ha dovuto scattare nel giallo per avvicinarsi,
## non lo cattura questo turno. Un raptor sconfitto non cattura piu' nessuno.
func _check_capture() -> void:
	if _raptor.defeated:
		return
	var d := _player.grid_position - _raptor.grid_position
	if abs(d.x) <= 1 and abs(d.y) <= 1 and _raptor.has_action_remaining():
		_trigger_lose()

## Il bottone "Attacca" e' disponibile solo nel turno del giocatore, a
## partita in corso, quando il raptor e' vivo e adiacente (anche in
## diagonale).
func _update_attack_button() -> void:
	if TurnManager.game_over or _raptor.defeated:
		_attack_button.disabled = true
		return
	if TurnManager.current_state != TurnManager.State.PLAYER_TURN:
		_attack_button.disabled = true
		return
	var d := _player.grid_position - _raptor.grid_position
	_attack_button.disabled = not (abs(d.x) <= 1 and abs(d.y) <= 1)

## Attacco del player: se va a segno sconfigge il raptor (rimuove la
## minaccia, non fa vincere da solo: bisogna comunque raggiungere l'uscita).
## Consuma comunque il turno, che vada a segno o no.
func _on_attack_pressed() -> void:
	if _attack_button.disabled:
		return
	if randf() < ATTACK_HIT_CHANCE:
		_raptor.defeat()
		SoundSystem.play_attack_hit()
	else:
		SoundSystem.play_attack_miss()
	_update_attack_button()
	TurnManager.end_player_turn()

func _trigger_win() -> void:
	TurnManager.trigger_game_over()
	SoundSystem.play_win()
	_show_result("USCITA RAGGIUNTA - HAI VINTO!", Color(0.25, 0.85, 0.35))

func _trigger_lose() -> void:
	TurnManager.trigger_game_over()
	SoundSystem.play_lose()
	_show_result("IL RAPTOR TI HA PRESO - GAME OVER", Color(0.9, 0.2, 0.2))

func _show_result(text: String, color: Color) -> void:
	_result_label.text = text
	_result_label.add_theme_color_override("font_color", color)
	_result_label.visible = true
	_end_turn_button.disabled = true
	_attack_button.disabled = true
	_retry_button.visible = true

func _on_retry_pressed() -> void:
	get_tree().reload_current_scene()
