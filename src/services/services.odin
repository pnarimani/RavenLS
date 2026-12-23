package services

import "../service"
import "checking"
import "indexing"

ALL := []service.Service {
	indexing.SERVICE,
	checking.SERVICE,
}
