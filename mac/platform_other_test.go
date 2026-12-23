//go:build !darwin

package main

import (
	"os"
	"testing"
	"time"
)

func TestLookingIsCheap(t *testing.T) {
	t.Setenv("CA_STORE", t.TempDir())
	listings = 0
	var g glance
	look := func(want bool, lists int) {
		t.Helper()
		for i := 0; i < 5; i++ {
			if got := g.running(); got != want {
				t.Fatalf("open: %v, want %v", got, want)
			}
		}
		if listings != lists {
			t.Fatalf("listed the programs %d times, want %d", listings, lists)
		}
	}
	look(false, 1)
	os.WriteFile(fake(), nil, 0o600)
	look(true, 2)
	os.Remove(fake())
	look(false, 3)
	g.listed = time.Now().Add(-2 * time.Minute) // a full look now and then
	look(false, 4)
}
