package main

import (
	lyrics "dux-media-standalone-lyrics/internal/lyrics"
	"strings"
	"testing"
)

func TestOriginalLRCParser(t *testing.T) {
	result, err := lyrics.ParseLRC([]byte("[00:02.00]Synthetic one\n[00:06.50]Synthetic two\n[00:09.00]Synthetic three"))
	if err != nil {
		t.Fatal(err)
	}
	if len(result.Synced) != 3 || result.Synced[0].Start != 2 || result.Synced[1].Start != 6.5 || result.Synced[2].Start != 9 {
		t.Fatal("unexpected parsed timestamps")
	}
}

func TestPrivateFrames(t *testing.T) {
	for _, s := range []string{"", "{}a\n", strings.Repeat("x", maxRequest+1), "{\"duration\":-1}\n"} {
		var p Params
		if readRequest(strings.NewReader(s), &p) == nil {
			t.Fatal("invalid frame accepted")
		}
	}
	var p Params
	if err := readRequest(strings.NewReader("{\"title\":\"Test Fixture\",\"allowNetwork\":false}\n"), &p); err != nil || p.AllowNetwork || p.Title != "Test Fixture" {
		t.Fatal("valid frame rejected")
	}
}
