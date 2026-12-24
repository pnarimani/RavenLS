package services

import "../service"
import "checking"
import "indexing"
import "refresh"

ALL := []service.Service {
	indexing.SERVICE,
	checking.SERVICE,
	refresh.SERVICE,
}
