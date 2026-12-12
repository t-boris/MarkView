package auth

import "github.com/golang-jwt/jwt/v5"

func Verify(raw string) (*jwt.Token, error) {
    return jwt.Parse(raw, nil)
}
