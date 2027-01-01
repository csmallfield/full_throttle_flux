extends SceneTree
## Is the snow that streams over the road in the storm as strong at every distance from the camera? It's drawn by two: the road's shader close
## by and precip_far.gdshader further out (shaders/env/snow_drift.gdshaderinc). A gap between them is a ring that travels with the player and
## seems to wipe the road. Flies the same way twice, without and with that snow, and prints how much light it adds to the road, by distance.
## Nowhere may it fall to less than half of its average between 20 and 75 m. Needs a window:
##
##   FTF_WEATHER=storm_the_drop godot --path . --resolution 1920x1080 --fixed-fps 60 -s res://tools/the_drop/snow_ring.gd -- [folder for pictures]

const PARTS := [[950.0, 1190.0], [1740.0, 1980.0], [2900.0, 3140.0], [5400.0, 5640.0]]     # lap metres
const EDGES := [10, 14, 18, 24, 30, 36, 42, 50, 60, 75, 95, 125]

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var outdir := args[0] if args.size() > 0 else ""
	if outdir:
		DirAccess.make_dir_recursive_absolute(outdir)
	await process_frame
	var storm: WeatherPreset = load("res://resources/weather/storm_the_drop.tres")
	var usual := storm.snow_drift
	var track: Node3D = load("res://scenes/tracks/test_circuit_7_live.tscn").instantiate()
	root.add_child(track)
	var profile: TrackProfile = load("res://resources/tracks/test_circuit_7_live.tres")
	var state: GDScript = load("res://scripts/env/environment_state.gd")   # by path: it needs the autoloads, which come after this script compiles
	state.install(root, track, profile)
	root.get_node("/root/GraphicsSettings").apply_track(track, profile.shadow_profile)
	var cam := Camera3D.new()
	cam.far = 4000.0
	cam.near = 0.3
	cam.fov = 82.5
	root.add_child(cam)
	cam.make_current()
	await process_frame
	var kit := UtopiaKit.new(track)
	for i in 200:
		await process_frame
	var sums: Array[PackedFloat64Array] = []
	var many := PackedInt32Array()
	for with in 2:
		storm.snow_drift = usual * with
		var sum := PackedFloat64Array()
		sum.resize(EDGES.size() - 1)
		many.resize(EDGES.size() - 1)
		many.fill(0)
		for part: Array in PARTS:
			var d: float = part[0]
			_put(cam, kit, d)
			for i in 60:
				await process_frame
			while d < part[1]:
				_put(cam, kit, d)
				await process_frame
				await RenderingServer.frame_post_draw
				var img := root.get_texture().get_image()
				if outdir and with and int(d) % 40 < 2:
					img.save_png(outdir.path_join("at_%04d.png" % int(d)))
				for ahead in range(2, 130, 2):
					var f := kit.frame(d + ahead)
					var c := kit.center(d + ahead)
					for lat in range(-20, 21, 4):
						var p := c + f.x * (lat + 0.37)
						var k := EDGES.bsearch(int(cam.global_position.distance_to(p)), false) - 1
						if k < 0 or k >= sum.size() or cam.is_position_behind(p):
							continue
						var q := Vector2i(cam.unproject_position(p))
						if Rect2i(Vector2i.ZERO, img.get_size()).has_point(q):
							sum[k] += img.get_pixelv(q).srgb_to_linear().get_luminance()
							many[k] += 1
				d += 2.0
		sums.append(sum)
	var adds := PackedFloat64Array()
	for k in many.size():
		adds.append((sums[1][k] - sums[0][k]) / maxi(many[k], 1))
		print("SNOW RING %3d-%3d m: %.4f" % [EDGES[k], EDGES[k + 1], adds[k]])
	var middle := 0.0
	var least := INF
	for k in range(3, 9):
		middle += adds[k] / 6.0
		least = minf(least, adds[k])
	print("SNOW RING: %s, least %.0f %% of the average" % ["PASS" if middle > 0.01 and least > 0.5 * middle else "FAIL", 100.0 * least / maxf(middle, 1e-6)])
	quit()


func _put(cam: Camera3D, kit: UtopiaKit, d: float) -> void:
	var f := kit.frame(d)
	var g := kit.frame(d + 20.0)
	cam.look_at_from_position(kit.center(d) + f.y * 7.4, kit.center(d + 20.0) + g.y * 5.2, f.y)
