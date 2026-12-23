package game

health := 10

heal :: proc(amount: int) {
	health += amount
}
