package game

health := 10

heal :: proc(amount: int) {
	health += amount
}

reset :: proc(bonus: int) {
	health = 10
}

revive :: proc() {
	if health <= 0 {
		health = 1
	}
}
