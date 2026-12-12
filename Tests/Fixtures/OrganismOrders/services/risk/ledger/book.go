package ledger

var exposure = map[string]int64{}

func Record(id string) {
    exposure[id]++
}
