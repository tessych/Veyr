// Standalone command bridge to the exact Dux v2.2.1 lyrics library.
// The original Dux lyrics lookup/selection/cache code runs without the shell daemon.
package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"time"

	lyrics "dux-media-standalone-lyrics/internal/lyrics"
)

type Params struct {
	Title        string `json:"title"`
	Artist       string `json:"artist"`
	Album        string `json:"album"`
	Duration     int    `json:"duration"`
	AllowNetwork bool   `json:"allowNetwork"`
	Source       string `json:"source"`
}

type Choices struct {
	Chosen  lyrics.Provider `json:"chosen"`
	Choices []lyrics.Choice `json:"choices"`
}

func execute(method string, p Params) (any, error) {
	cache := os.Getenv("XDG_CACHE_HOME")
	if cache == "" {
		return nil, errors.New("standalone cache directory not set")
	}
	client := lyrics.New(lyrics.Options{
		CacheDir:  filepath.Join(cache, "dms", "lyrics"),
		UserAgent: "DuxMediaStandalone/1 (+https://github.com/duxlabs-dev/dux-shell)",
	})
	defer client.Prune()

	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()

	// The standalone player only uses a public metadata-based provider.
	// Do not send account IDs, cookies, browser URLs, local file paths or credentials.
	req := lyrics.Request{
		Title:     p.Title,
		Artist:    p.Artist,
		Album:     p.Album,
		Duration:  time.Duration(p.Duration) * time.Second,
		CacheOnly: !p.AllowNetwork,
		Providers: []lyrics.Provider{"lrclib"},
	}
	switch method {
	case "lyrics.get":
		return client.Lookup(ctx, req)
	case "lyrics.choices":
		choices, err := client.Choices(ctx, req)
		if err != nil {
			return nil, err
		}
		return Choices{client.Chosen(req), choices}, nil
	case "lyrics.choose":
		if p.Source != "" && p.Source != "lrclib" {
			return nil, errors.New("unsupported standalone provider")
		}
		if err := client.Choose(req, lyrics.Provider(p.Source)); err != nil {
			return nil, err
		}
		return map[string]bool{"success": true}, nil
	default:
		return nil, fmt.Errorf("unsupported method")
	}
}

const maxRequest = 16384

// One bounded newline-delimited message; Quickshell keeps the pipe open until exit.
func readRequest(in io.Reader, p *Params) error {
	r := bufio.NewReaderSize(in, maxRequest+1)
	line, err := r.ReadSlice('\n')
	if (err != nil && err != io.EOF) || len(line) > maxRequest || len(bytes.TrimSpace(line)) == 0 {
		return errors.New("invalid request")
	}
	if err = json.Unmarshal(line, p); err != nil || len(p.Title) > 2048 || len(p.Artist) > 2048 || len(p.Album) > 2048 || p.Duration < 0 || p.Duration > 604800 || len(p.Source) > 32 {
		return errors.New("invalid request")
	}
	return nil
}

func main() {
	var p Params
	response := map[string]any{}
	if len(os.Args) != 2 || readRequest(os.Stdin, &p) != nil {
		response["error"] = "invalid request"
	} else {
		result, err := execute(os.Args[1], p)
		if err != nil {
			response["error"] = "lyrics request failed"
		} else {
			response["result"] = result
		}
	}
	data, err := json.Marshal(response)
	if err != nil || len(data) > 262140 {
		data = []byte(`{"error":"lyrics response too large"}`)
	}
	if _, err = os.Stdout.Write(append(data, '\n')); err != nil {
		os.Exit(1)
	}
}
