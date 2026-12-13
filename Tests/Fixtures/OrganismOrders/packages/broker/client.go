package broker

import "net/http"

func Quote(symbol string) (*http.Response, error) {
    return http.Get("https://api.broker.example/v1/quotes/" + symbol)
}
