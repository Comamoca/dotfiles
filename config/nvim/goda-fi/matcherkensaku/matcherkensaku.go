// Package matcherkensaku is the filter "matcherkensaku": the items that match
// every word of the input as a Migemo pattern, so that "kensaku" also finds
// "検索", "けんさく" and "ケンサク".
//
// The patterns come from kensaku#query() of goda-kensaku
// (~/.ghq/github.com/Comamoca/goda-kensaku), asked in the JavaScript syntax
// (g:kensaku#rxop#javascript), which Go's regexp reads. goda-kensaku runs in
// its own process, so the filter asks Vim rather than linking a Go package.
//
// A word that starts with "!" excludes the items that contain it, as in
// matchersubstring. When goda-kensaku is not running, kensaku#query() returns
// ” and the word matches literally.
package matcherkensaku

import (
	"context"
	"regexp"
	"strings"
	"sync"

	"github.com/Shougo/goda-fi.vim/fi"
	"github.com/Shougo/goda.vim/sdk"
)

// Params are the filter params.
type Params struct {
	// HighlightMatched: the highlight group of what matched ("": none).
	HighlightMatched string `json:"highlightMatched"`
	// Limit: at most this many items.
	Limit int `json:"limit"`
	// MaxLength: longer items do not match.
	MaxLength int `json:"maxLength"`
}

type filter struct {
	p Params

	mu    sync.Mutex
	cache map[string]string // word -> Migemo pattern ("" for none)
}

// New returns the filter; the zero Params are matchersubstring's defaults:
// 1000 items, of 500 bytes at most.
func New(p Params) fi.Filter {
	if p.Limit <= 0 {
		p.Limit = 1000
	}
	if p.MaxLength <= 0 {
		p.MaxLength = 500
	}
	return &filter{p: p, cache: map[string]string{}}
}

func (*filter) Name() string { return "matcherkensaku" }

type token struct {
	negate bool
	value  string // lowercased when ignoring case (negate only)
	re     *regexp.Regexp
}

// pattern returns the Migemo pattern of word in the JavaScript syntax, or ""
// when goda-kensaku gives none. Only patterns are cached, so a word asked
// before goda-kensaku started is asked again.
func (f *filter) pattern(ctx context.Context, h sdk.Host, word string) string {
	f.mu.Lock()
	p, ok := f.cache[word]
	f.mu.Unlock()
	if ok {
		return p
	}
	r, err := h.Call(ctx, "kensaku#query", word, map[string]any{"rxop": rxopJavaScript})
	if err != nil {
		return ""
	}
	p, _ = r.(string)
	if p != "" {
		f.mu.Lock()
		f.cache[word] = p
		f.mu.Unlock()
	}
	return p
}

// rxopJavaScript is g:kensaku#rxop#javascript of goda-kensaku: the syntax
// that Go's regexp reads.
var rxopJavaScript = map[string]any{
	"or":         "|",
	"startGroup": "(?:",
	"endGroup":   ")",
	"startClass": "[",
	"endClass":   "]",
	"newline":    "",
	"escape":     `\\.[]{}()*+-?^$|`,
}

func (f *filter) tokens(ctx context.Context, h sdk.Host, input string, ignoreCase bool) []token {
	flags := ""
	if ignoreCase {
		flags = "(?i)"
	}
	var out []token
	for _, w := range strings.Fields(input) {
		if strings.HasPrefix(w, "!") {
			v := w[1:]
			if v == "" {
				continue
			}
			if ignoreCase {
				v = strings.ToLower(v)
			}
			out = append(out, token{negate: true, value: v})
			continue
		}
		src := regexp.QuoteMeta(w)
		if p := f.pattern(ctx, h, w); p != "" {
			src = p
		}
		re, err := regexp.Compile(flags + src)
		if err != nil {
			re = regexp.MustCompile(flags + regexp.QuoteMeta(w))
		}
		out = append(out, token{re: re})
	}
	return out
}

func (f *filter) Filter(ctx context.Context, h sdk.Host, a fi.FilterArgs) ([]fi.Item, error) {
	if strings.TrimSpace(a.Input) == "" {
		return a.Items, nil
	}
	p := f.p
	if err := fi.Decode(a.FilterParams, &p); err != nil {
		return nil, err
	}
	ignoreCase := a.IgnoreCase()
	ts := f.tokens(ctx, h, a.Input, ignoreCase)
	out := make([]fi.Item, 0, min(len(a.Items), p.Limit))
	for _, it := range a.Items {
		key := it.MatcherKey()
		if key == "" || len(key) > p.MaxLength {
			continue
		}
		lower := key
		if ignoreCase {
			lower = strings.ToLower(key)
		}
		ok := true
		for _, t := range ts {
			if t.negate {
				ok = !strings.Contains(lower, t.value)
			} else {
				ok = t.re.MatchString(key)
			}
			if !ok {
				break
			}
		}
		if !ok {
			continue
		}
		if p.HighlightMatched != "" {
			it = highlight(it, ts, p.HighlightMatched)
		}
		out = append(out, it)
		if len(out) >= p.Limit {
			break
		}
	}
	return out, nil
}

// highlight adds the highlights of the last match of every word in the text
// shown.
func highlight(it fi.Item, ts []token, group string) fi.Item {
	text := it.Text()
	hls := append([]fi.Highlight(nil), it.Highlights...)
	for _, t := range ts {
		if t.negate {
			continue
		}
		ms := t.re.FindAllStringIndex(text, -1)
		if len(ms) == 0 {
			continue
		}
		m := ms[len(ms)-1]
		if m[1] <= m[0] {
			continue
		}
		hls = append(hls, fi.Highlight{Name: "matched", HlGroup: group, Col: m[0] + 1, Width: m[1] - m[0]})
	}
	it.Highlights = hls
	return it
}
