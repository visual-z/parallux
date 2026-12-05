package main

import (
	"slices"
	"strings"
	"testing"
)

const frame = "pkg.(*Type).fn(private-argument)\n\t/private/source.go:25 +0x42 sp=0x10 fp=0x20 pc="

func TestTraceKeepsOnlyPCsFromTheFirstRunningGoroutine(t *testing.T) {
	input := "panic: " + strings.Repeat("private", 9000) + "\n\ngoroutine 3 gp=0x10 m=2 [running, locked to thread]:\n" + frame + "0xa1\n" + frame + "0xa2\n" + frame + "0x10-private\ncreated by pkg.start\n\t/private/source.go:1 +0x22 sp=0x10 fp=0x20 pc=0xff\n\ngoroutine 4 [running]:\n" + frame + "0xee\n"
	pcs, err := tracePCs(strings.NewReader(input))
	if err != nil || !slices.Equal(pcs, []uint64{0xa1, 0xa2}) {
		t.Fatalf("want only the two physical PCs, got %x (%v)", pcs, err)
	}
}
func TestTraceIsBoundedAndIgnoresOrdinaryStderr(t *testing.T) {
	trace := "goroutine 4 [running]:\n" + strings.Repeat(frame+"0x1234\n", maxFrames+5)
	for _, tc := range []struct {
		input string
		want  int
	}{{"", 0}, {trace, 0}, {"fatal error: fixture\n" + trace, maxFrames}} {
		in := strings.NewReader(tc.input)
		pcs, err := tracePCs(in)
		if err != nil || len(pcs) != tc.want || in.Len() != 0 {
			t.Fatalf("want %d PCs and drained pipe; got %d, %d unread, %v", tc.want, len(pcs), in.Len(), err)
		}
	}
}
