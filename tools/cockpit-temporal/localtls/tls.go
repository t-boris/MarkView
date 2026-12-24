package localtls

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"errors"
	"math/big"
	"net"
	"os"
	"path/filepath"
	"time"
)

// Files are ephemeral per app launch and must live in a private directory.
type Files struct {
	CA   string `json:"ca"`
	Cert string `json:"cert"`
	Key  string `json:"key"`
}

// authority signs the identity of one launch.
type authority struct {
	certificate *x509.Certificate
	key         *ecdsa.PrivateKey
	der         []byte
}

func Generate(dir string) (Files, error) {
	info, err := os.Lstat(dir)
	if err != nil || !info.IsDir() || info.Mode().Perm()&0077 != 0 {
		return Files{}, errors.New("TLS directory must be private")
	}
	now := time.Now()
	ca, err := newAuthority(now)
	if err != nil {
		return Files{}, err
	}
	certDER, keyDER, err := newIdentity(now, ca)
	if err != nil {
		return Files{}, err
	}
	result := Files{CA: filepath.Join(dir, "ca.pem"), Cert: filepath.Join(dir, "identity.pem"), Key: filepath.Join(dir, "identity-key.pem")}
	for _, item := range []struct {
		path  string
		block *pem.Block
	}{
		{result.CA, &pem.Block{Type: "CERTIFICATE", Bytes: ca.der}}, {result.Cert, &pem.Block{Type: "CERTIFICATE", Bytes: certDER}}, {result.Key, &pem.Block{Type: "PRIVATE KEY", Bytes: keyDER}},
	} {
		if err := writeNewPEM(item.path, item.block); err != nil {
			return Files{}, err
		}
	}
	return result, nil
}

func newKeyAndSerial() (*ecdsa.PrivateKey, *big.Int, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, nil, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 120))
	if err != nil {
		return nil, nil, err
	}
	return key, serial, nil
}

func newAuthority(now time.Time) (authority, error) {
	key, serial, err := newKeyAndSerial()
	if err != nil {
		return authority{}, err
	}
	template := &x509.Certificate{SerialNumber: serial, Subject: pkix.Name{CommonName: "MarkView local Temporal CA"}, NotBefore: now.Add(-time.Minute), NotAfter: now.AddDate(10, 0, 1), IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign | x509.KeyUsageDigitalSignature}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		return authority{}, err
	}
	certificate, err := x509.ParseCertificate(der)
	if err != nil {
		return authority{}, err
	}
	return authority{certificate: certificate, key: key, der: der}, nil
}

// newIdentity returns the certificate and private key that both ends of the local connection present.
func newIdentity(now time.Time, ca authority) ([]byte, []byte, error) {
	key, serial, err := newKeyAndSerial()
	if err != nil {
		return nil, nil, err
	}
	leaf := &x509.Certificate{SerialNumber: serial, Subject: pkix.Name{CommonName: "localhost"}, NotBefore: now.Add(-time.Minute), NotAfter: now.AddDate(10, 0, 0), DNSNames: []string{"localhost"}, IPAddresses: []net.IP{net.ParseIP("127.0.0.1"), net.ParseIP("::1")}, KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth, x509.ExtKeyUsageClientAuth}}
	certDER, err := x509.CreateCertificate(rand.Reader, leaf, ca.certificate, &key.PublicKey, ca.key)
	if err != nil {
		return nil, nil, err
	}
	keyDER, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		return nil, nil, err
	}
	return certDER, keyDER, nil
}

// writeNewPEM never overwrites: an existing file is an error.
func writeNewPEM(path string, block *pem.Block) error {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	err = pem.Encode(f, block)
	closeErr := f.Close()
	if err != nil {
		return err
	}
	return closeErr
}

func Client(files Files) (*tls.Config, error) {
	ca, err := os.ReadFile(files.CA)
	if err != nil {
		return nil, err
	}
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(ca) {
		return nil, errors.New("invalid local CA")
	}
	cert, err := tls.LoadX509KeyPair(files.Cert, files.Key)
	if err != nil {
		return nil, err
	}
	return &tls.Config{MinVersion: tls.VersionTLS12, RootCAs: roots, Certificates: []tls.Certificate{cert}, ServerName: "localhost"}, nil
}
