extends Node
# Probe: frame cost after the fight starts, and where the triangles are.
var f := 0
var t0 := 0
func _tris(m: Mesh) -> int:
	var n := 0
	for i in m.get_surface_count():
		var a := m.surface_get_arrays(i)
		n += (a[Mesh.ARRAY_INDEX].size() if a[Mesh.ARRAY_INDEX] else a[Mesh.ARRAY_VERTEX].size()) / 3
	return n
func _process(_d: float) -> void:
	f += 1
	if f == 200:
		t0 = Time.get_ticks_usec()
	if f == 500:
		var P := Performance
		print("cpu frame avg %.2f ms over 300 frames; draw_calls %d objects %d prims %d" % [(Time.get_ticks_usec() - t0) / 300000.0,
			P.get_monitor(P.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), P.get_monitor(P.RENDER_TOTAL_OBJECTS_IN_FRAME),
			P.get_monitor(P.RENDER_TOTAL_PRIMITIVES_IN_FRAME)])
		var groups := {}
		for n in get_tree().root.find_children("*", "GeometryInstance3D", true, false):
			var key: String = n.get_parent().name if n.get_parent() is Node3D and String(n.get_parent().get_parent().name) == "Rig" else n.get_class()
			var t := 0
			if n is MeshInstance3D and n.mesh:
				t = _tris(n.mesh)
			elif n is MultiMeshInstance3D:
				t = _tris(n.multimesh.mesh) * n.multimesh.instance_count
			key = "fighter" if String(n.get_path()).contains("Rig") else (String(n.name) if n is MultiMeshInstance3D else "arena")
			groups[key] = groups.get(key, 0) + t
		print(groups)
		get_tree().quit()
