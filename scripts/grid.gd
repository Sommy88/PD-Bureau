class_name Grid
extends TileMap

## Griglia isometrica 20x20. Genera il TileSet proceduralmente (nessun asset
## esterno) e offre le query di base che gli altri sistemi useranno (
## walkability, costi di movimento, linea di vista, conversioni cella<->mondo).

const LAYER := 0

enum Terrain {
	DEEP_WATER,    # Acqua fonda
	SHALLOW_WATER, # Acqua poco profonda
	BARREN,        # Area brulla
	LIGHT_VEG,     # Area con poca vegetazione
	DENSE_VEG,     # Area con molta vegetazione
	LOW_OBSTACLES, # Area con ostacoli bassi
	HIGH_OBSTACLES,# Area con ostacoli alti
}

enum UnitKind { HUMAN, RAPTOR }

const TERRAIN_COLORS: Array[Color] = [
	Color(0.05, 0.12, 0.42), # Acqua fonda: blu scuro
	Color(0.35, 0.68, 0.88), # Acqua poco profonda: azzurro
	Color(0.62, 0.52, 0.15), # Area brulla: giallo scuro
	Color(0.55, 0.75, 0.40), # Poca vegetazione: verde chiaro
	Color(0.14, 0.38, 0.16), # Molta vegetazione: verde scuro
	Color(0.75, 0.75, 0.75), # Ostacoli bassi: grigio chiaro
	Color(0.32, 0.32, 0.35), # Ostacoli alti: grigio scuro
]

## Fattore che riduce il range di vista quando la linea passa per questo
## terreno (1.0 = nessuna riduzione). Irrilevante per i terreni in
## TERRAIN_BLOCKS_SIGHT, che bloccano comunque del tutto.
const TERRAIN_SIGHT_FACTOR: Array[float] = [
	0.25, # Acqua fonda
	1.0,  # Acqua poco profonda
	1.0,  # Area brulla
	0.75, # Poca vegetazione
	0.33, # Molta vegetazione
	1.0,  # Ostacoli bassi (per ora non riducono la vista)
	0.0,  # Ostacoli alti (irrilevante: bloccano comunque)
]

const TERRAIN_BLOCKS_SIGHT: Array[bool] = [
	false, false, false, false, false, false, true,
]

const TERRAIN_BLOCKS_MOVEMENT: Array[bool] = [
	false, false, false, false, false, false, true,
]

## Costo di movimento per entrare nella cella, per tipo di unita'. Gli
## ostacoli bassi hanno un costo fisso ("scavalcarli"), non una percentuale
## del costo base; gli ostacoli alti sono bloccati a monte da is_walkable.
const HUMAN_MOVE_COST: Array[float] = [2.0, 1.33, 1.0, 1.33, 2.0, 5.0, 0.0]
const RAPTOR_MOVE_COST: Array[float] = [3.0, 1.33, 1.0, 1.0, 1.5, 10.0, 0.0]

## Raggio (in celle) del rumore generato entrando in questa cella muovendosi.
## Gli ostacoli alti sono impassabili: non si puo' mai generare rumore li'.
const TERRAIN_NOISE_RADIUS: Array[int] = [5, 12, 3, 5, 2, 9, 0]

const HIGHLIGHT_LAYER := 1
const SOURCE_HIGHLIGHT_BLUE := 100
const SOURCE_HIGHLIGHT_YELLOW := 101

const NEIGHBOR_DIRS: Array[Vector2i] = [
	Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0),
]

# Celle non attraversabili (ostacoli alti).
var _blocked_cells: Dictionary = {}
var _occupied_cells: Dictionary = {}
var _terrain_overrides: Dictionary = {}
var _biome_noise := FastNoiseLite.new()
var _astar := AStarGrid2D.new()
var _cost_labels: Node2D
var _noise_markers: Node2D
var _noise_preview: Node2D

func _ready() -> void:
	_biome_noise.seed = 1234
	_biome_noise.frequency = 0.08
	tile_set = _build_tileset()
	add_layer(-1) # layer 1: evidenziazione del range di movimento
	_fill_grid()
	_setup_astar()
	_cost_labels = Node2D.new()
	_cost_labels.name = "CostLabels"
	add_child(_cost_labels)
	_noise_markers = Node2D.new()
	_noise_markers.name = "NoiseMarkers"
	add_child(_noise_markers)
	_noise_preview = Node2D.new()
	_noise_preview.name = "NoisePreview"
	add_child(_noise_preview)

func _setup_astar() -> void:
	_astar.region = Rect2i(0, 0, GridConfig.WIDTH, GridConfig.HEIGHT)
	_astar.cell_size = Vector2(1, 1)
	_astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	_astar.update()
	for y in range(GridConfig.HEIGHT):
		for x in range(GridConfig.WIDTH):
			var cell := Vector2i(x, y)
			_astar.set_point_solid(cell, _blocked_cells.has(cell))

func _build_tileset() -> TileSet:
	var size := GridConfig.TILE_SIZE
	var ts := TileSet.new()
	ts.tile_shape = TileSet.TILE_SHAPE_ISOMETRIC
	ts.tile_layout = TileSet.TILE_LAYOUT_DIAMOND_DOWN
	ts.tile_size = size

	var source_id := 0
	for base_color: Color in TERRAIN_COLORS:
		var outline: Color = base_color.darkened(0.45)
		var light := _make_diamond_texture(size.x, size.y, base_color, outline)
		var dark := _make_diamond_texture(size.x, size.y, base_color.darkened(0.15), outline)
		ts.add_source(_make_source(light, size), source_id)
		ts.add_source(_make_source(dark, size), source_id + 1)
		source_id += 2

	var blue := Color(0.25, 0.55, 0.95, 0.2)
	var yellow := Color(0.95, 0.85, 0.2, 0.2)
	var blue_tex := _make_diamond_texture(size.x, size.y, blue, Color(blue.r, blue.g, blue.b, 0.85))
	var yellow_tex := _make_diamond_texture(size.x, size.y, yellow, Color(yellow.r, yellow.g, yellow.b, 0.85))
	ts.add_source(_make_source(blue_tex, size), SOURCE_HIGHLIGHT_BLUE)
	ts.add_source(_make_source(yellow_tex, size), SOURCE_HIGHLIGHT_YELLOW)
	return ts

func _make_source(texture: ImageTexture, size: Vector2i) -> TileSetAtlasSource:
	var src := TileSetAtlasSource.new()
	src.texture = texture
	src.texture_region_size = size
	src.create_tile(Vector2i(0, 0))
	return src

## Disegna un rombo (diamante) pieno con un bordo piu' scuro, usato come
## placeholder visivo per ogni tile isometrica.
func _make_diamond_texture(w: int, h: int, fill: Color, outline: Color) -> ImageTexture:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var hw := w / 2.0
	var hh := h / 2.0
	for y in range(h):
		for x in range(w):
			var d: float = abs(x - hw) / hw + abs(y - hh) / hh
			if d <= 1.0:
				img.set_pixel(x, y, outline if d > 0.9 else fill)
	return ImageTexture.create_from_image(img)

func _fill_grid() -> void:
	for y in range(GridConfig.HEIGHT):
		for x in range(GridConfig.WIDTH):
			var cell := Vector2i(x, y)
			var terrain := get_terrain(cell)
			if TERRAIN_BLOCKS_MOVEMENT[terrain]:
				_blocked_cells[cell] = true
			var shade := (x + y) % 2
			var source_id := terrain * 2 + shade
			set_cell(LAYER, cell, source_id, Vector2i(0, 0))

## Terreno della cella (Terrain). Se e' stata sovrascritta con set_terrain
## (es. per scolpire una stanza fissa) vince quella; altrimenti deriva dal
## rumore Perlin, per ottenere macchie organiche invece di bande nette.
func get_terrain(cell: Vector2i) -> Terrain:
	if _terrain_overrides.has(cell):
		return _terrain_overrides[cell]
	var n := _biome_noise.get_noise_2d(cell.x, cell.y)
	if n < -0.5:
		return Terrain.DEEP_WATER
	elif n < -0.25:
		return Terrain.SHALLOW_WATER
	elif n < 0.0:
		return Terrain.BARREN
	elif n < 0.2:
		return Terrain.LIGHT_VEG
	elif n < 0.4:
		return Terrain.DENSE_VEG
	elif n < 0.55:
		return Terrain.LOW_OBSTACLES
	return Terrain.HIGH_OBSTACLES

## Sovrascrive il terreno di una cella dopo la generazione procedurale (es.
## per scolpire una stanza fissa), aggiornando tile disegnato, blocco al
## movimento e AStar in modo coerente.
func set_terrain(cell: Vector2i, terrain: Terrain) -> void:
	_terrain_overrides[cell] = terrain
	if TERRAIN_BLOCKS_MOVEMENT[terrain]:
		_blocked_cells[cell] = true
	else:
		_blocked_cells.erase(cell)
	_astar.set_point_solid(cell, _blocked_cells.has(cell) or _occupied_cells.has(cell))
	var shade := (cell.x + cell.y) % 2
	var source_id := terrain * 2 + shade
	set_cell(LAYER, cell, source_id, Vector2i(0, 0))

## Cella scelta a caso tra tutte quelle con il terreno indicato e libere
## (usato per piazzamenti procedurali, es. lo spawn del raptor nella
## vegetazione fitta). Ritorna Vector2i(-1,-1) se non ce n'e' nessuna.
func find_random_terrain_cell(terrain: Terrain) -> Vector2i:
	var candidates: Array[Vector2i] = []
	for y in range(GridConfig.HEIGHT):
		for x in range(GridConfig.WIDTH):
			var cell := Vector2i(x, y)
			if get_terrain(cell) == terrain and is_walkable(cell):
				candidates.append(cell)
	if candidates.is_empty():
		return Vector2i(-1, -1)
	return candidates[randi_range(0, candidates.size() - 1)]

## Costo in "punti movimento" per entrare nella cella, per tipo di unita'
## (gli ostacoli alti sono bloccati a monte da is_walkable).
func get_move_cost(cell: Vector2i, unit_kind: UnitKind) -> float:
	var terrain := get_terrain(cell)
	if unit_kind == UnitKind.HUMAN:
		return HUMAN_MOVE_COST[terrain]
	return RAPTOR_MOVE_COST[terrain]

func get_noise_radius(cell: Vector2i) -> int:
	return TERRAIN_NOISE_RADIUS[get_terrain(cell)]

## Mostra brevemente un cerchio rosso (raggio reale del rumore, riempimento
## leggero e bordo netto) con un "!" al centro sulla cella dove e' stato
## generato un rumore, poi svanisce.
func show_noise_marker(cell: Vector2i, radius_cells: int) -> void:
	if radius_cells <= 0:
		return
	var circle := _make_noise_circle(radius_cells, Color(0.9, 0.15, 0.15, 0.1), Color(0.9, 0.15, 0.15, 0.85))
	circle.position = cell_to_world(cell)
	_noise_markers.add_child(circle)
	_fade_and_free(circle, 1.0, 0.5)

	var label := Label.new()
	label.text = "!"
	label.size = Vector2(40, 40)
	label.position = cell_to_world(cell) - Vector2(20, 20)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 28)
	label.add_theme_color_override("font_color", Color(0.9, 0.15, 0.15))
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 4)
	_noise_markers.add_child(label)
	_fade_and_free(label, 1.0, 0.5)

## Anteprima (persistente finche' non richiamata o pulita) del rumore che
## verrebbe generato passando per ciascuna cella del percorso: un cerchio
## per cella, sovrapposti, cosi' si vede l'ingombro totale prima di muoversi.
func show_noise_preview(path: Array) -> void:
	clear_noise_preview()
	for cell: Vector2i in path:
		var radius := get_noise_radius(cell)
		if radius <= 0:
			continue
		var circle := _make_noise_circle(radius, Color(0.95, 0.75, 0.15, 0.1), Color(0.95, 0.75, 0.15, 0.85))
		circle.position = cell_to_world(cell)
		_noise_preview.add_child(circle)

func clear_noise_preview() -> void:
	for child: Node in _noise_preview.get_children():
		child.queue_free()

## Cerchio con riempimento leggero (fill_color) e bordo netto (border_color)
## attorno all'intera area, cosi' il confine resta ben visibile anche con
## un riempimento quasi trasparente e piu' cerchi sovrapposti.
func _make_noise_circle(radius_cells: int, fill_color: Color, border_color: Color) -> Node2D:
	var radius_world: float = radius_cells * (GridConfig.TILE_SIZE.x / 2.0)
	var points := _make_circle_points(radius_world)

	var container := Node2D.new()

	var fill := Polygon2D.new()
	fill.polygon = points
	fill.color = fill_color
	container.add_child(fill)

	var border := Line2D.new()
	var closed_points := points.duplicate()
	closed_points.append(points[0])
	border.points = closed_points
	border.width = 2.0
	border.default_color = border_color
	container.add_child(border)

	return container

func _make_circle_points(radius: float, segments: int = 24) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in range(segments):
		var angle: float = (float(i) / segments) * TAU
		points.append(Vector2(cos(angle), sin(angle)) * radius)
	return points

func _fade_and_free(node: CanvasItem, delay: float, duration: float) -> void:
	var tween := create_tween()
	tween.tween_interval(delay)
	tween.tween_property(node, "modulate:a", 0.0, duration)
	tween.tween_callback(node.queue_free)

func is_within_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.x < GridConfig.WIDTH and cell.y >= 0 and cell.y < GridConfig.HEIGHT

func is_walkable(cell: Vector2i) -> bool:
	return is_within_bounds(cell) and not _blocked_cells.has(cell) and not _occupied_cells.has(cell)

## Segna/libera una cella come occupata da un'unita' (player o raptor), cosi'
## nessuno puo' muoversi sopra un'altra unita'. Aggiorna anche l'AStar usato
## dal pathfinding.
func set_occupied(cell: Vector2i, occupied: bool) -> void:
	if occupied:
		_occupied_cells[cell] = true
	else:
		_occupied_cells.erase(cell)
	_astar.set_point_solid(cell, _blocked_cells.has(cell) or occupied)

func cell_to_world(cell: Vector2i) -> Vector2:
	return map_to_local(cell)

func world_to_cell(world_pos: Vector2) -> Vector2i:
	return local_to_map(world_pos)

## Linea di vista: vero se "to" e' entro max_range celle da "from" e la
## vista non e' bloccata da ostacoli alti ne' ridotta sotto la distanza
## effettiva da acqua fonda/vegetazione lungo la linea (Bresenham).
func has_line_of_sight(from: Vector2i, to: Vector2i, max_range: int) -> bool:
	var distance := Vector2(to - from).length()
	if distance > max_range:
		return false
	var effective_range: float = max_range
	for cell: Vector2i in _bresenham_line(from, to):
		var terrain := get_terrain(cell)
		if TERRAIN_BLOCKS_SIGHT[terrain]:
			return false
		var candidate: float = max_range * TERRAIN_SIGHT_FACTOR[terrain]
		if candidate < effective_range:
			effective_range = candidate
	return distance <= effective_range

func _bresenham_line(from: Vector2i, to: Vector2i) -> Array:
	var points: Array[Vector2i] = []
	var x := from.x
	var y := from.y
	var dx: int = abs(to.x - x)
	var dy: int = abs(to.y - y)
	var sx := 1 if to.x > x else -1
	var sy := 1 if to.y > y else -1
	var err := dx - dy
	while true:
		points.append(Vector2i(x, y))
		if x == to.x and y == to.y:
			break
		var e2 := err * 2
		if e2 > -dy:
			err -= dy
			x += sx
		if e2 < dx:
			err += dx
			y += sy
	return points

## Percorso ortogonale tra due celle (esclude la cella di partenza).
## Ritorna un array vuoto se "to" non e' raggiungibile.
func find_path(from: Vector2i, to: Vector2i) -> Array:
	if not is_walkable(to):
		return []
	# "from" e' quasi sempre solido nell'AStar perche' occupato dall'unita'
	# stessa che sta chiedendo il percorso: va tolto temporaneamente,
	# altrimenti AStarGrid2D non trova alcun path a partire da un punto solido.
	var from_was_solid := _astar.is_point_solid(from)
	if from_was_solid:
		_astar.set_point_solid(from, false)
	var full_path: Array = _astar.get_id_path(from, to)
	if from_was_solid:
		_astar.set_point_solid(from, true)
	if full_path.is_empty():
		return []
	return full_path.slice(1)

## Dijkstra limitato da budget: ritorna { cella: costo_cumulativo } per tutte
## le celle raggiungibili da "from" spendendo al massimo "budget" punti
## movimento (ortogonale, tiene conto di get_move_cost per unit_kind).
## Include "from" con costo 0.
func compute_reachable(from: Vector2i, budget: float, unit_kind: UnitKind) -> Dictionary:
	var costs := {from: 0.0}
	var frontier: Array[Vector2i] = [from]
	while not frontier.is_empty():
		var best_index := 0
		for i in range(1, frontier.size()):
			if costs[frontier[i]] < costs[frontier[best_index]]:
				best_index = i
		var current: Vector2i = frontier.pop_at(best_index)
		var current_cost: float = costs[current]

		for dir: Vector2i in NEIGHBOR_DIRS:
			var neighbor := current + dir
			if not is_walkable(neighbor):
				continue
			var new_cost: float = current_cost + get_move_cost(neighbor, unit_kind)
			if new_cost > budget:
				continue
			if not costs.has(neighbor) or new_cost < costs[neighbor]:
				costs[neighbor] = new_cost
				frontier.append(neighbor)
	return costs

## Disegna sul layer di evidenziazione le celle raggiungibili: blu entro
## blue_budget, giallo entro yellow_budget (stile XCOM: manovra/sprint).
## Ogni cella riceve anche un'etichetta col costo per raggiungerla.
func show_movement_range(reachable: Dictionary, blue_budget: float, yellow_budget: float) -> void:
	clear_movement_range()
	for cell: Vector2i in reachable.keys():
		var cost: float = reachable[cell]
		if cost <= 0.0:
			continue # non evidenziare la cella di partenza
		var source_id := SOURCE_HIGHLIGHT_BLUE if cost <= blue_budget else SOURCE_HIGHLIGHT_YELLOW
		set_cell(HIGHLIGHT_LAYER, cell, source_id, Vector2i(0, 0))
		_add_cost_label(cell, cost)

func _add_cost_label(cell: Vector2i, cost: float) -> void:
	var label := Label.new()
	label.text = str(ceili(cost))
	label.size = Vector2(70, 26)
	label.position = cell_to_world(cell) - Vector2(35, 13)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 4)
	_cost_labels.add_child(label)

func clear_movement_range() -> void:
	clear_layer(HIGHLIGHT_LAYER)
	for child: Node in _cost_labels.get_children():
		child.queue_free()

## BFS alla cella libera piu' vicina (usato per correggere uno spawn caduto
## su un tile bloccato).
func find_nearest_walkable(from: Vector2i) -> Vector2i:
	if is_walkable(from):
		return from
	var visited := {from: true}
	var queue: Array[Vector2i] = [from]
	while not queue.is_empty():
		var current: Vector2i = queue.pop_front()
		for dir: Vector2i in NEIGHBOR_DIRS:
			var neighbor := current + dir
			if not is_within_bounds(neighbor) or visited.has(neighbor):
				continue
			visited[neighbor] = true
			if is_walkable(neighbor):
				return neighbor
			queue.append(neighbor)
	return from
