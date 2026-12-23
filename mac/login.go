package main

// Switching the signed-in account without signing out. While Claude is
// closed, its sign-in files are copied aside and another account's are put
// back. They stay encrypted with the key Claude keeps in this Mac user's
// Keychain, so copies only work for this user on this Mac.

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

var (
	accountID  = regexp.MustCompile(`^[0-9a-fA-F-]{36}$`)
	loginDirs  = []string{"Local Storage", "Session Storage", "IndexedDB"}
	loginFiles = []string{"Cookies", "Cookies-journal", "Network/Cookies", "Network/Cookies-journal"}
	loginKeys  = []string{"oauth:tokenCache", "oauth:tokenCacheV2", "lastKnownAccountUuid", "lastActiveOrgUuid"}
)

func (c *Core) configPath() string { return filepath.Join(c.AppDir, "config.json") }
func (c *Core) logins() string     { return filepath.Join(c.Store, "logins") }

func (c *Core) config() (*object, error) {
	b, err := os.ReadFile(c.configPath())
	if errors.Is(err, os.ErrNotExist) {
		return &object{}, nil
	} else if err != nil {
		return nil, err
	}
	if s := strings.TrimSpace(string(b)); s == "" || s == "null" { // Claude starts afresh with these too
		return &object{}, nil
	}
	return parseObject(b)
}

func hasToken(o *object) bool { return o.get(loginKeys[0]) != nil || o.get(loginKeys[1]) != nil }

// The account Claude is signed in to now, "" if none.
func (c *Core) signedIn() (string, error) {
	o, err := c.config()
	if err != nil || !hasToken(o) {
		return "", err
	}
	return o.str("lastKnownAccountUuid"), nil
}

// Accounts with a saved sign-in.
func (c *Core) savedLogins() map[string]bool {
	m := map[string]bool{}
	ents, _ := os.ReadDir(c.logins())
	for _, e := range ents {
		if accountID.MatchString(e.Name()) && exists(filepath.Join(c.logins(), e.Name(), "login.json")) {
			m[e.Name()] = true
		}
	}
	return m
}

// The organization each account has open, by account (lower case): from its
// saved sign-in, or for the one signed in now, from Claude's settings. If
// neither says, the one Claude's log says it opened last.
func (c *Core) activeOrgs() map[string]string {
	m := c.openedOrgs()
	add := func(id string, o *object) {
		// An account that has only ever had one organization open has that one.
		if k := strings.ToLower(id); accountID.MatchString(id) && m[k] == "" {
			var orgs []string
			ents, _ := os.ReadDir(filepath.Join(c.AppDir, "local-agent-mode-sessions", id))
			for _, e := range ents {
				if e.IsDir() && accountID.MatchString(e.Name()) {
					orgs = append(orgs, e.Name())
				}
			}
			if len(orgs) == 1 {
				m[k] = orgs[0]
			}
		}
		if org := o.str("lastActiveOrgUuid"); accountID.MatchString(id) && accountID.MatchString(org) {
			m[strings.ToLower(id)] = org
		}
	}
	for id := range c.savedLogins() {
		if o, err := readObject(filepath.Join(c.logins(), id, "login.json")); err == nil {
			add(id, o)
		}
	}
	if cfg, err := c.config(); err == nil && hasToken(cfg) {
		add(cfg.str("lastKnownAccountUuid"), cfg)
	}
	return m
}

var openedLine = regexp.MustCompile(`\[LocalSessionManager\] Initialization succeeded .*accountId=([0-9a-fA-F-]{36}), orgId=([0-9a-fA-F-]{36})`)

// The organization whose chats Claude last loaded, by account (lower case),
// according to its log.
func (c *Core) openedOrgs() map[string]string {
	m := map[string]string{}
	b, _ := os.ReadFile(c.ClaudeLog)
	for _, x := range openedLine.FindAllSubmatch(b, -1) {
		m[strings.ToLower(string(x[1]))] = string(x[2])
	}
	return m
}

// If saving was cut short, the previous copy is still there as "<id>.old".
func (c *Core) repairLogins() {
	olds, _ := filepath.Glob(filepath.Join(c.logins(), "*.old"))
	for _, o := range olds {
		if p := strings.TrimSuffix(o, ".old"); !exists(p) {
			os.Rename(o, p)
		}
	}
}

// Copies the current sign-in aside. Returns its account, "" if signed out.
// Fails (changing nothing) if there is a sign-in that can't be saved whole.
func (c *Core) saveLogin() (string, error) {
	if c.running() {
		return "", errRunning
	}
	cfg, err := c.config()
	if err != nil {
		return "", err
	}
	if !hasToken(cfg) {
		return "", nil
	}
	id := cfg.str("lastKnownAccountUuid")
	if !accountID.MatchString(id) {
		return "", errors.New("couldn't tell which account Claude is signed in to, so its sign-in can't be saved; nothing was changed")
	}
	dest := filepath.Join(c.logins(), id)
	tmp, old := dest+".saving", dest+".old"
	if err := os.RemoveAll(tmp); err != nil {
		return "", err
	}
	if err := os.MkdirAll(tmp, 0o700); err != nil {
		return "", err
	}
	for _, d := range loginDirs {
		if src := filepath.Join(c.AppDir, d); exists(src) {
			if err := copyTree(src, filepath.Join(tmp, d)); err != nil {
				return "", err
			}
		}
	}
	for _, f := range loginFiles {
		if src := filepath.Join(c.AppDir, filepath.FromSlash(f)); exists(src) {
			if err := copyFile(src, filepath.Join(tmp, filepath.FromSlash(f))); err != nil {
				return "", err
			}
		}
	}
	// A part that isn't there now but was saved before is kept: a switch that was
	// cut short (the Mac turned off) can have taken it away, and then this is the
	// only copy. Cookies are kept only if there are none now, and always with
	// their own journal, never with another one.
	keep := func(part string) error {
		had, to := filepath.Join(dest, filepath.FromSlash(part)), filepath.Join(tmp, filepath.FromSlash(part))
		if exists(to) || !exists(had) {
			return nil
		}
		return copyTree(had, to)
	}
	parts := loginDirs
	if !exists(filepath.Join(c.AppDir, "Cookies")) && !exists(filepath.Join(c.AppDir, "Network", "Cookies")) {
		for _, f := range loginFiles {
			os.Remove(filepath.Join(tmp, filepath.FromSlash(f)))
		}
		parts = append(append([]string{}, loginDirs...), loginFiles...)
	}
	for _, p := range parts {
		if err := keep(p); err != nil {
			return "", err
		}
	}
	keys := &object{}
	for _, k := range loginKeys {
		if v := cfg.get(k); v != nil {
			keys.set(k, v)
		}
	}
	if err := os.WriteFile(filepath.Join(tmp, "login.json"), keys.bytes(), 0o600); err != nil {
		return "", err
	}
	syncTree(tmp)
	if err := os.RemoveAll(old); err != nil {
		return "", err
	}
	if exists(dest) {
		if err := os.Rename(dest, old); err != nil {
			return "", err
		}
	}
	if err := os.Rename(tmp, dest); err != nil {
		if exists(old) {
			os.Rename(old, dest)
		}
		return "", err
	}
	os.RemoveAll(old)
	return id, nil
}

// Takes the (already saved) sign-in out, so Claude shows its sign-in screen.
// Its settings go first: if this is cut short, Claude counts as signed out, so
// what is left here can't be taken for a whole sign-in and saved over the good copy.
func (c *Core) removeActiveLogin() error {
	cfg, err := c.config()
	if err != nil {
		return err
	}
	for _, k := range loginKeys {
		cfg.del(k)
	}
	if err := step(); err != nil {
		return err
	}
	if err := writeFile(c.configPath(), cfg.bytes(), 0o600); err != nil {
		return err
	}
	for _, d := range loginDirs {
		if err := step(); err != nil {
			return err
		}
		if err := os.RemoveAll(filepath.Join(c.AppDir, d)); err != nil {
			return err
		}
	}
	for _, f := range loginFiles {
		if err := step(); err != nil {
			return err
		}
		if err := os.Remove(filepath.Join(c.AppDir, filepath.FromSlash(f))); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
	}
	return nil
}

// Puts a saved sign-in back. One file in use doesn't stop the rest.
func (c *Core) restoreLogin(id string) error {
	src := filepath.Join(c.logins(), id)
	keys, err := readObject(filepath.Join(src, "login.json"))
	if err != nil {
		return err
	}
	var failed error
	try := func(e error) {
		if e != nil && failed == nil {
			failed = e
		}
	}
	for _, d := range loginDirs {
		from, to := filepath.Join(src, d), filepath.Join(c.AppDir, d)
		if !exists(from) {
			continue
		}
		if e := os.RemoveAll(to); e != nil {
			try(e)
			continue
		}
		try(copyTree(from, to))
		syncTree(to)
	}
	for _, f := range loginFiles {
		if from := filepath.Join(src, filepath.FromSlash(f)); exists(from) {
			to := filepath.Join(c.AppDir, filepath.FromSlash(f))
			try(copyFile(from, to))
			syncFile(to)
		}
	}
	cfg, err := c.config()
	if err != nil {
		return err
	}
	for _, k := range keys.fields {
		cfg.set(k.Key, k.Val)
	}
	try(writeFile(c.configPath(), cfg.bytes(), 0o600))
	return failed
}

// Signs Claude in to a saved account; with id "", to none (its sign-in
// screen). The current sign-in is saved first, and put back on failure.
func (c *Core) switchLogin(id string) error {
	if id != "" {
		k, err := readObject(filepath.Join(c.logins(), id, "login.json"))
		if err != nil || !accountID.MatchString(id) {
			return errors.New("there's no saved sign-in for this account yet")
		}
		if !hasToken(k) {
			return errors.New("the saved sign-in for this account is incomplete. Use Add account to sign in to it once more")
		}
	}
	previous, err := c.saveLogin()
	if err != nil {
		return err
	}
	err = c.removeActiveLogin()
	if err == nil && id != "" {
		err = c.restoreLogin(id)
	}
	if err == nil {
		return nil
	}
	if previous == "" {
		return err
	}
	if e := c.restoreLogin(previous); e != nil {
		return fmt.Errorf("%w. Claude may show its sign-in screen; the sign-in of the account you had open is still saved here", err)
	}
	return fmt.Errorf("%w. You're still signed in to the same account as before", err)
}

func (c *Core) forgetLogin(id string) error {
	if !accountID.MatchString(id) {
		return errors.New("unexpected account id; nothing was changed")
	}
	return os.RemoveAll(filepath.Join(c.logins(), id))
}
