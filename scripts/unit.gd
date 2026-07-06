class_name Unit
extends Node2D

## Base per le entita' che occupano una cella della griglia (player, raptor).
## Gestisce la posizione logica su griglia e il movimento animato.

signal moved(from: Vector2i, to: Vector2i)

const MOVE_DURATION := 0.15

var grid_position: Vector2i = Vector2i.ZERO

## Posiziona l'unita' su una cella senza animazione (usato all'avvio).
func place_at(cell: Vector2i, grid: Grid) -> void:
	grid_position = cell
	grid.set_occupied(cell, true)
	position = grid.cell_to_world(cell)

## Aggiorna la posizione logica e anima lo spostamento visivo.
## Ritorna il Tween: chi chiama puo' fare "await move_to(...).finished".
func move_to(cell: Vector2i, grid: Grid) -> Tween:
	var from := grid_position
	grid.set_occupied(from, false)
	grid_position = cell
	grid.set_occupied(cell, true)
	NoiseSystem.emit_noise(cell, grid.get_noise_radius(cell))
	var tween := create_tween()
	tween.tween_property(self, "position", grid.cell_to_world(cell), MOVE_DURATION)
	moved.emit(from, cell)
	return tween

## Anima lo spostamento lungo una sequenza di celle (es. calcolata con
## Grid.find_path), una alla volta. Si interrompe se una cella nel frattempo
## diventa non attraversabile.
func follow_path(path: Array, grid: Grid) -> void:
	for cell: Vector2i in path:
		if not grid.is_walkable(cell):
			break
		await move_to(cell, grid).finished
