//go:build ignore
// +build ignore

// fuzz_clock_test.go — benbjohnson/clock's OSS-Fuzz harness
// (projects/clock/fuzz_test.go in google/oss-fuzz), vendored here so the integration owns it.
// It is a native Go fuzz harness (`func FuzzClock(f *testing.F)`) in package `clock`, built by
// go-118-fuzz-build. The fuzzed surface is the Mock clock: NewMock/Add/Set/Timer — parsing two
// duration strings and an RFC3339 timestamp, then driving the mock's timer bookkeeping.
//
// The `//go:build ignore` constraint above keeps this file OUT of the repo's normal package
// build and `go test ./...` (it lives under mayhem/ but declares `package clock`). build.sh
// copies it to the repo ROOT *with the ignore constraint stripped* before invoking
// go-118-fuzz-build, so the fuzz build sees a normal package-`clock` harness (exactly like
// OSS-Fuzz's own build.sh: `mv $SRC/fuzz_test.go $SRC/clock/`).

package clock

import (
	"testing"
	"time"
)

func FuzzClock(f *testing.F) {
	f.Add("1s", "2023-01-01T00:00:00Z", "1s")
	f.Fuzz(func(t *testing.T, addString, setString, timerString string) {
		addTime, err := time.ParseDuration(addString)
		if err != nil {
			return
		}
		setTime, err := time.Parse(time.RFC3339, setString)
		if err != nil {
			return
		}
		timerTime, err := time.ParseDuration(timerString)
		if err != nil {
			return
		}
		m := NewMock()
		m.Add(addTime)
		m.Set(setTime)
		m.Timer(timerTime)
	})
}
