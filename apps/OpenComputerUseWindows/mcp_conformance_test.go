package main

// Runs the language-neutral MCP fixtures in tests/mcp-conformance (format: that directory's README) against runMCP.
// The Swift server runs the same files, so a behaviour change on one platform shows up as a fixture failure on the
// others. This file is byte-identical in the Linux and Windows modules and uses only runMCP and the standard library.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

const (
	mcpConformanceFixtureDir = "../../tests/mcp-conformance"
	mcpConformanceKillSwitch = "OPEN_COMPUTER_USE_DISABLE_MODERN_MCP"
	mcpConformanceTimeout    = 5 * time.Second
	mcpConformanceMaxLines   = 64
)

var mcpConformanceFixtureFiles = []string{
	"legacy.json",
	"notifications.json",
	"framing.json",
	"modern.json",
	"kill-switch.json",
}

type mcpConformanceFile struct {
	Cases []mcpConformanceCase `json:"cases"`
}

type mcpConformanceCase struct {
	Name        string               `json:"name"`
	Spec        string               `json:"spec"`
	Platforms   []string             `json:"platforms"`
	Environment map[string]string    `json:"environment"`
	Steps       []mcpConformanceStep `json:"steps"`
}

type mcpConformanceStep struct {
	Send   json.RawMessage         `json:"send"`
	Raw    *string                 `json:"raw"`
	Expect []mcpConformanceMatcher `json:"expect"`
}

type mcpConformanceMatcher struct {
	Match       json.RawMessage        `json:"match"`
	Equals      []mcpConformanceEquals `json:"equals"`
	Present     [][]string             `json:"present"`
	Absent      [][]string             `json:"absent"`
	Passthrough bool                   `json:"passthrough"`
}

type mcpConformanceEquals struct {
	Path  []string        `json:"path"`
	Value json.RawMessage `json:"value"`
}

func TestMCPConformanceFixtures(t *testing.T) {
	for _, fileName := range mcpConformanceFixtureFiles {
		fileName := fileName
		t.Run(strings.TrimSuffix(fileName, ".json"), func(t *testing.T) {
			fixture := loadMCPConformanceFile(t, fileName)
			ran := 0
			for _, fixtureCase := range fixture.Cases {
				if !mcpConformanceRunsOnGo(fixtureCase.Platforms) {
					continue
				}
				ran++
				fixtureCase := fixtureCase
				t.Run(fixtureCase.Name, func(t *testing.T) {
					runMCPConformanceCase(t, fixtureCase)
				})
			}
			if ran == 0 {
				t.Errorf("%s has no case for the go runner", fileName)
			}
		})
	}
}

func loadMCPConformanceFile(t *testing.T, fileName string) mcpConformanceFile {
	t.Helper()
	path := filepath.Join(mcpConformanceFixtureDir, fileName)
	data, err := os.ReadFile(path)
	if err != nil {
		absolute, _ := filepath.Abs(path)
		t.Fatalf("cannot read MCP conformance fixture %s: %v", absolute, err)
	}
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.UseNumber()
	decoder.DisallowUnknownFields()
	var fixture mcpConformanceFile
	if err := decoder.Decode(&fixture); err != nil {
		t.Fatalf("%s is not a valid fixture file: %v", path, err)
	}
	if len(fixture.Cases) == 0 {
		t.Fatalf("%s has no cases", path)
	}
	seen := map[string]bool{}
	for _, fixtureCase := range fixture.Cases {
		if fixtureCase.Name == "" || seen[fixtureCase.Name] {
			t.Fatalf("%s has a missing or duplicate case name %q", path, fixtureCase.Name)
		}
		seen[fixtureCase.Name] = true
	}
	return fixture
}

func mcpConformanceRunsOnGo(platforms []string) bool {
	if platforms == nil {
		return true
	}
	for _, platform := range platforms {
		if platform == "go" {
			return true
		}
	}
	return false
}

func runMCPConformanceCase(t *testing.T, fixtureCase mcpConformanceCase) {
	// Start from an empty kill switch so the developer's shell cannot leak in, then apply the fixture environment.
	t.Setenv(mcpConformanceKillSwitch, "")
	for key, value := range fixtureCase.Environment {
		t.Setenv(key, value)
	}
	killSwitch := fixtureCase.Environment[mcpConformanceKillSwitch]
	if len(fixtureCase.Steps) == 0 {
		t.Fatalf("case has no steps")
	}

	for index, step := range fixtureCase.Steps {
		label := fmt.Sprintf("step %d", index+1)
		input, err := mcpConformanceStepInput(step)
		if err != nil {
			t.Fatalf("%s: %v", label, err)
		}
		if step.Expect == nil {
			t.Fatalf("%s has no expect array", label)
		}

		output, finished, runErr := runMCPConformanceStep(input)
		if !finished {
			t.Errorf("%s: runMCP did not return within %s; first lines: %q", label, mcpConformanceTimeout, mcpConformanceFirstLines(output, 3))
			continue
		}
		if runErr != nil {
			t.Errorf("%s: runMCP returned an error: %v", label, runErr)
		}

		lines, framingErrors := mcpConformanceSplitOutput(output)
		for _, framingError := range framingErrors {
			t.Errorf("%s: %s", label, framingError)
		}
		if len(lines) != len(step.Expect) {
			t.Errorf("%s: expected %d output line(s), got %d: %q", label, len(step.Expect), len(lines), lines)
			continue
		}

		passthrough := false
		for lineIndex, matcher := range step.Expect {
			passthrough = passthrough || matcher.Passthrough
			for _, failure := range mcpConformanceFailures(matcher, lines[lineIndex]) {
				t.Errorf("%s line %d: %s; line: %s", label, lineIndex+1, failure, lines[lineIndex])
			}
		}

		if passthrough {
			// The downstream server's own reply is what runMCP prints with the modern path switched off.
			t.Setenv(mcpConformanceKillSwitch, "1")
			legacyOutput, legacyFinished, _ := runMCPConformanceStep(input)
			t.Setenv(mcpConformanceKillSwitch, killSwitch)
			switch {
			case !legacyFinished:
				t.Errorf("%s: runMCP with the kill switch set did not return within %s", label, mcpConformanceTimeout)
			case !bytes.Equal(output, legacyOutput):
				t.Errorf("%s: output is not the legacy server's reply byte for byte\n got: %q\nwant: %q", label, output, legacyOutput)
			}
		}
	}
}

// mcpConformanceStepInput returns the bytes written to the server: send serialized on one line plus "\n", or raw.
func mcpConformanceStepInput(step mcpConformanceStep) (string, error) {
	switch {
	case len(step.Send) > 0 && step.Raw == nil:
		trimmed := bytes.TrimSpace(step.Send)
		if len(trimmed) == 0 || (trimmed[0] != '{' && trimmed[0] != '[') {
			return "", fmt.Errorf("send must be a JSON object or array")
		}
		var compact bytes.Buffer
		if err := json.Compact(&compact, trimmed); err != nil {
			return "", fmt.Errorf("send is not valid JSON: %w", err)
		}
		return compact.String() + "\n", nil
	case len(step.Send) == 0 && step.Raw != nil:
		return *step.Raw, nil
	default:
		return "", fmt.Errorf("a step needs exactly one of send or raw")
	}
}

// runMCPConformanceStep runs runMCP on input in a goroutine and waits at most mcpConformanceTimeout. A goroutine that
// does not return keeps running until the test binary exits; it only ever touches its own capped writer, never t.
func runMCPConformanceStep(input string) (output []byte, finished bool, err error) {
	writer := &mcpConformanceCappedWriter{maxLines: mcpConformanceMaxLines}
	done := make(chan error, 1)
	go func() {
		done <- runMCP(strings.NewReader(input), writer)
	}()
	timer := time.NewTimer(mcpConformanceTimeout)
	defer timer.Stop()
	select {
	case err := <-done:
		return writer.Bytes(), true, err
	case <-timer.C:
		return writer.Bytes(), false, nil
	}
}

// mcpConformanceCappedWriter keeps at most maxLines newline-terminated lines and drops everything after them, so a
// server stuck in a loop cannot exhaust memory.
type mcpConformanceCappedWriter struct {
	mu       sync.Mutex
	maxLines int
	lines    int
	buffer   bytes.Buffer
}

func (w *mcpConformanceCappedWriter) Write(p []byte) (int, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	for _, b := range p {
		if w.lines >= w.maxLines {
			break
		}
		w.buffer.WriteByte(b)
		if b == '\n' {
			w.lines++
		}
	}
	return len(p), nil
}

func (w *mcpConformanceCappedWriter) Bytes() []byte {
	w.mu.Lock()
	defer w.mu.Unlock()
	return append([]byte(nil), w.buffer.Bytes()...)
}

func mcpConformanceFirstLines(output []byte, count int) []string {
	lines := strings.SplitAfter(string(output), "\n")
	if len(lines) > count {
		lines = lines[:count]
	}
	return lines
}

// mcpConformanceSplitOutput checks that the output is whole lines, each ending in exactly one "\n" with no other line
// break, and returns them without the newline.
func mcpConformanceSplitOutput(output []byte) ([]string, []string) {
	if len(output) == 0 {
		return nil, nil
	}
	var framingErrors []string
	text := string(output)
	if !strings.HasSuffix(text, "\n") {
		framingErrors = append(framingErrors, fmt.Sprintf("output does not end in a newline: %q", text))
	}
	lines := strings.Split(strings.TrimSuffix(text, "\n"), "\n")
	for _, line := range lines {
		if strings.Contains(line, "\r") {
			framingErrors = append(framingErrors, fmt.Sprintf("output line holds a carriage return: %q", line))
		}
	}
	return lines, framingErrors
}

// mcpConformanceFailures lists every way line breaks matcher's match, equals, present and absent rules.
func mcpConformanceFailures(matcher mcpConformanceMatcher, line string) []string {
	actual, err := mcpConformanceDecode([]byte(line))
	if err != nil {
		return []string{fmt.Sprintf("is not JSON: %v", err)}
	}
	object, ok := actual.(map[string]any)
	if !ok {
		return []string{"is not a JSON object"}
	}

	var failures []string
	if len(matcher.Match) > 0 {
		expected, err := mcpConformanceDecode(matcher.Match)
		if err != nil {
			return []string{fmt.Sprintf("fixture match is not JSON: %v", err)}
		}
		if !mcpConformanceIsSubset(expected, object) {
			failures = append(failures, fmt.Sprintf("does not match %s", matcher.Match))
		}
	}
	for _, rule := range matcher.Equals {
		if len(rule.Value) == 0 {
			failures = append(failures, fmt.Sprintf("fixture equals rule for %q has no value", rule.Path))
			continue
		}
		expected, err := mcpConformanceDecode(rule.Value)
		if err != nil {
			failures = append(failures, fmt.Sprintf("fixture equals value is not JSON: %v", err))
			continue
		}
		value, found := mcpConformanceValueAt(object, rule.Path)
		if !found {
			failures = append(failures, fmt.Sprintf("value at %q is missing, expected exactly %s", rule.Path, rule.Value))
		} else if !mcpConformanceIsEqual(expected, value) {
			failures = append(failures, fmt.Sprintf("value at %q is %s, expected exactly %s", rule.Path, mcpConformanceText(value), rule.Value))
		}
	}
	for _, path := range matcher.Present {
		if _, found := mcpConformanceValueAt(object, path); !found {
			failures = append(failures, fmt.Sprintf("lacks %q", path))
		}
	}
	for _, path := range matcher.Absent {
		if _, found := mcpConformanceValueAt(object, path); found {
			failures = append(failures, fmt.Sprintf("has %q, which must be absent", path))
		}
	}
	return failures
}

func mcpConformanceDecode(data []byte) (any, error) {
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.UseNumber()
	var value any
	if err := decoder.Decode(&value); err != nil {
		return nil, err
	}
	if decoder.More() {
		return nil, fmt.Errorf("trailing data after the JSON value")
	}
	return value, nil
}

// mcpConformanceValueAt follows object keys; a key whose value is JSON null counts as found.
func mcpConformanceValueAt(object map[string]any, path []string) (any, bool) {
	var current any = object
	for _, key := range path {
		dictionary, ok := current.(map[string]any)
		if !ok {
			return nil, false
		}
		next, found := dictionary[key]
		if !found {
			return nil, false
		}
		current = next
	}
	return current, true
}

// mcpConformanceIsSubset matches objects as a subset (every expected key exists and matches recursively); everything
// else must be equal.
func mcpConformanceIsSubset(expected, actual any) bool {
	expectedObject, ok := expected.(map[string]any)
	if !ok {
		return mcpConformanceIsEqual(expected, actual)
	}
	actualObject, ok := actual.(map[string]any)
	if !ok {
		return false
	}
	for key, value := range expectedObject {
		actualValue, found := actualObject[key]
		if !found || !mcpConformanceIsSubset(value, actualValue) {
			return false
		}
	}
	return true
}

// mcpConformanceIsEqual is exact JSON equality; numbers compare by value.
func mcpConformanceIsEqual(expected, actual any) bool {
	switch expectedValue := expected.(type) {
	case nil:
		return actual == nil
	case bool:
		actualValue, ok := actual.(bool)
		return ok && actualValue == expectedValue
	case string:
		actualValue, ok := actual.(string)
		return ok && actualValue == expectedValue
	case json.Number:
		actualValue, ok := actual.(json.Number)
		if !ok {
			return false
		}
		left, leftOK := new(big.Rat).SetString(expectedValue.String())
		right, rightOK := new(big.Rat).SetString(actualValue.String())
		return leftOK && rightOK && left.Cmp(right) == 0
	case []any:
		actualValue, ok := actual.([]any)
		if !ok || len(actualValue) != len(expectedValue) {
			return false
		}
		for index := range expectedValue {
			if !mcpConformanceIsEqual(expectedValue[index], actualValue[index]) {
				return false
			}
		}
		return true
	case map[string]any:
		actualValue, ok := actual.(map[string]any)
		if !ok || len(actualValue) != len(expectedValue) {
			return false
		}
		for key, value := range expectedValue {
			other, found := actualValue[key]
			if !found || !mcpConformanceIsEqual(value, other) {
				return false
			}
		}
		return true
	default:
		return false
	}
}

func mcpConformanceText(value any) string {
	data, err := json.Marshal(value)
	if err != nil {
		return fmt.Sprintf("%v", value)
	}
	return string(data)
}
