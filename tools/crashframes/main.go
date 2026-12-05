// Command crashframes extracts only numeric program counters from a Go fatal
// traceback. It is an opt-in developer tool, never part of the installed app.
package main

import (
	"bufio"
	"bytes"
	"fmt"
	"io"
	"os"
	"strconv"
	"strings"
)

// runtime/traceback.go prints up to 50 inner and 50 outer frames.
const maxFrames = 100

// Do not keep panic strings, symbol arguments, paths or even whole arbitrary
// lines. Drain through EOF even after the first stack: closing the pipe early
// would change the behaviour of the process we are diagnosing.
func tracePCs(in io.Reader) ([]uint64, error) {
	reader := bufio.NewReader(in)
	var pcs []uint64
	var fatal, running, done, continuation bool
	for {
		chunk, err := reader.ReadSlice('\n')
		if !continuation && !done {
			line := bytes.TrimSuffix(chunk, []byte{'\n'})
			if !fatal {
				// Only classify the prefix, even if a huge panic message spans buffers.
				fatal = bytes.HasPrefix(line, []byte("panic: ")) || bytes.HasPrefix(line, []byte("fatal error: ")) || bytes.HasPrefix(line, []byte("SIGSEGV:")) || bytes.HasPrefix(line, []byte("SIGBUS:"))
			} else if err != bufio.ErrBufferFull {
				text := string(line)
				if !running {
					running = strings.HasPrefix(text, "goroutine ") && (strings.Contains(text, " [running,") || strings.Contains(text, " [running]")) && strings.HasSuffix(text, "]:")
				} else if text == "" || strings.HasPrefix(text, "created by ") || strings.HasPrefix(text, "goroutine ") {
					done = true
				} else if strings.HasPrefix(text, "\t") && strings.Contains(text, " sp=0x") && strings.Contains(text, " fp=0x") {
					if _, hex, ok := strings.Cut(text, " pc=0x"); ok {
						if pc, e := strconv.ParseUint(hex, 16, 64); e == nil && pc != 0 {
							pcs = append(pcs, pc)
							done = len(pcs) == maxFrames
						}
					}
				}
			}
		}
		continuation = err == bufio.ErrBufferFull
		if err == io.EOF {
			return pcs, nil
		}
		if err != nil && !continuation {
			return nil, err
		}
	}
}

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
