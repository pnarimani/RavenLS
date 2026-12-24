package game

health := 10

heal :: proc(amount: int) {
	health += amount
}

revive :: proc() {
	if health <= 0 {
		health = 1
	}
}
