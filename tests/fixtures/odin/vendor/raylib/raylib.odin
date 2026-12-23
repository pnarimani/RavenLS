package raylib

foreign import library "raylib.a"

Color :: distinct [4]u8

Vector2 :: [2]f32

@(default_calling_convention = "c")
foreign library {
	InitWindow :: proc(width, height: i32, title: cstring) ---
	DrawCircleV :: proc(center: Vector2, radius: f32, color: Color) ---
}
