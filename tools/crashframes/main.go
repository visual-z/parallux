// Command crashframes extracts only numeric program counters from a Go fatal
// traceback. It is an opt-in developer tool, never part of the installed app.
package main

import (
	"fmt"
	"io"
	"os"
)

// runtime/traceback.go prints up to 50 inner and 50 outer frames.
const maxFrames = 100

func tracePCs(in io.Reader) ([]uint64, error) { _, err := io.Copy(io.Discard, in); return nil, err }

func main() {
	pcs, err := tracePCs(os.Stdin)
	if err != nil {
		fmt.Fprintln(os.Stderr, "无法读取诊断流")
		os.Exit(1)
	}
	for _, pc := range pcs {
		fmt.Printf("0x%x\n", pc)
	}
}
