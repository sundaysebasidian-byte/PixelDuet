package main

import (
	"crypto"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	_ "embed"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const version = "0.1.0"
const currentBuild = 1
const repo = "https://github.com/sundaysebasidian-byte/PixelDuet"
const channel = "https://raw.githubusercontent.com/sundaysebasidian-byte/PixelDuet/trunk/updates/windows-stable.json"

// Set to the release-machine public key at build time, never a private key.
// An unenrolled build can visit the first-party release page but cannot self-install.
//
//go:embed windows-spki.txt
var rawUpdatePublicKey string
var updatePublicKey = strings.TrimSpace(rawUpdatePublicKey)

type manifest struct {
	Schema, Build             int
	Version, Platform, SHA256 string
	Size                      int64
}
type envelope struct{ Payload, Signature string }

func unpack(data []byte, key string) (manifest, error) {
	var m manifest
	var e envelope
	pub, err := base64.StdEncoding.DecodeString(key)
	if err != nil {
		return m, errors.New("unavailable update public key")
	}
	if err = json.Unmarshal(data, &e); err != nil {
		return m, err
	}
	buf, err := base64.StdEncoding.DecodeString(e.Payload)
	if err != nil {
		return m, err
	}
	sig, err := base64.StdEncoding.DecodeString(e.Signature)
	anyKey, keyErr := x509.ParsePKIXPublicKey(pub)
	signer, ok := anyKey.(*rsa.PublicKey)
	digest := sha256.Sum256(buf)
	if err != nil || keyErr != nil || !ok || signer.N.BitLen() < 3072 || signer.E != 65537 || rsa.VerifyPKCS1v15(signer, crypto.SHA256, digest[:], sig) != nil {
		return m, errors.New("invalid update signature")
	}
	if err = json.Unmarshal(buf, &m); err != nil {
		return m, err
	}
	var a, b, c int
	n, err := fmt.Sscanf(m.Version, "%d.%d.%d", &a, &b, &c)
	v := fmt.Sprintf("%d.%d.%d", a, b, c)
	validHash, err2 := hex.DecodeString(m.SHA256)
	if err != nil || n != 3 || a < 0 || b < 0 || c < 0 || m.Version != v || m.Schema != 1 || m.Platform != "windows-amd64" || m.Build < 1 || m.Size < 1 || m.Size > 32<<20 || err2 != nil || len(validHash) != 32 {
		return m, errors.New("invalid Windows update manifest")
	}
	return m, nil
}
func (m manifest) url() string {
	return repo + "/releases/download/windows-v" + m.Version + "/PixelDuet.exe"
}
func verifyContent(r io.Reader, m manifest, w io.Writer) error {
	h := sha256.New()
	count, err := io.Copy(io.MultiWriter(h, w), io.LimitReader(r, m.Size+1))
	if err != nil {
		return err
	}
	if count != m.Size || !strings.EqualFold(m.SHA256, hex.EncodeToString(h.Sum(nil))) {
		return errors.New("package size or SHA-256 did not match")
	}
	return nil
}

var transport = &http.Client{Timeout: 90 * time.Second, CheckRedirect: func(req *http.Request, via []*http.Request) error {
	if len(via) > 5 || !trustedURL(req.URL) {
		return errors.New("unexpected release host")
	}
	return nil
}}

func trustedURL(s *url.URL) bool {
	if s.Scheme != "https" || s.User != nil || s.Port() != "" {
		return false
	}
	switch s.Hostname() {
	case "github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com", "raw.githubusercontent.com":
		return true
	}
	return false
}
func fetch(address string) (io.ReadCloser, error) {
	res, err := transport.Get(address)
	if err != nil {
		return nil, err
	}
	if res.StatusCode != 200 {
		res.Body.Close()
		return nil, fmt.Errorf("HTTP %d", res.StatusCode)
	}
	return res.Body, nil
}
