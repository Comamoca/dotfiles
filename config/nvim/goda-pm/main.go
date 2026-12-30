// Command goda-pm-config is coma's goda-pm.vim configuration (the successor
// of dpp.vim's dpp.ts): an ordinary Go program that goda-pm.vim builds into
// its binary (g:goda_pm#config_dir in init.lua points here).
//
// goda_pm#make_state() rebuilds it by itself when a *.go file or go.mod here
// is newer than the binary, so editing this file and running :GodaPmMakeState
// is enough. Go is taken from PATH (pkgs.go in packages/development.nix).
package main

import (
	"context"

	"github.com/Shougo/goda-pm-ext-lazy.vim/ext/lazy"
	"github.com/Shougo/goda-pm-ext/ext/installer"
	"github.com/Shougo/goda-pm-ext/ext/protocol/git"
	"github.com/Shougo/goda-pm-ext/ext/toml"
	"github.com/Shougo/goda-pm.vim/pm"
)

func main() {
	b := pm.New()
	b.AddProtocol(git.New())
	b.AddExt(installer.New())
	b.SetConfig(config)
	b.Main()
}

// tomlFiles are loaded in order: a later plugin of the same name replaces an
// earlier one (as recordPlugins of dpp.ts did).
var tomlFiles = []struct {
	path string
	lazy bool
}{
	{"$BASE_DIR/dpp.toml", false},
	{"$BASE_DIR/dpp_lazy.toml", true},
	{"$BASE_DIR/lsp.toml", true},
	{"$BASE_DIR/ddc.toml", true},
}

func config(ctx context.Context, c *pm.ConfigArgs) (*pm.ConfigReturn, error) {
	c.Options.Protocols = []string{"git"}

	recordPlugins := map[string]pm.Plugin{}
	var names []string
	ftplugins := map[string]string{}
	var hooksFiles []string
	var multipleHooks []pm.MultipleHook
	var checkFiles []string

	for _, f := range tomlFiles {
		t, err := toml.Load(ctx, c.Host, f.path, pm.Plugin{"lazy": f.lazy})
		if err != nil {
			return nil, err
		}
		for _, p := range t.Plugins {
			if _, ok := recordPlugins[p.Name()]; !ok {
				names = append(names, p.Name())
			}
			recordPlugins[p.Name()] = p
		}
		pm.MergeFtplugins(ftplugins, t.Ftplugins)
		multipleHooks = append(multipleHooks, t.MultipleHooks...)
		if t.HooksFile != "" {
			hooksFiles = append(hooksFiles, t.HooksFile)
		}

		// The state is made again when a TOML file changes
		// (goda_pm#check_files()).
		full, err := pm.Expand(ctx, c.Host, f.path)
		if err != nil {
			return nil, err
		}
		checkFiles = append(checkFiles, full)
	}

	plugins := make([]pm.Plugin, 0, len(names))
	for _, n := range names {
		plugins = append(plugins, recordPlugins[n])
	}
	r, err := lazy.MakeState(ctx, c.Host, plugins)
	if err != nil {
		return nil, err
	}

	return &pm.ConfigReturn{
		CheckFiles:    checkFiles,
		Ftplugins:     ftplugins,
		HooksFiles:    hooksFiles,
		MultipleHooks: multipleHooks,
		Plugins:       r.Plugins,
		StateLines:    r.StateLines,
	}, nil
}
