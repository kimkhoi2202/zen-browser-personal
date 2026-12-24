"""Drives the windowless test desktop started by scripts/test-desktop.sh.

    python3 scripts/lib/desktop.py state            Spaces, folders and tabs as the desktop has them
    python3 scripts/lib/desktop.py sync             sync now and wait for it to finish
    python3 scripts/lib/desktop.py eval '<js>'      run chrome JavaScript, print the result
    python3 scripts/lib/desktop.py signin <email>   sign in (the password is read from stdin)
"""

import json
import pathlib
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from marionette_client import Marionette  # noqa: E402

PORT = 28530


def connect():
    m = Marionette(port=PORT).connect(wait=60)
    m.start_session()
    m.set_context("chrome")
    # Marionette points the account server at a dummy address to keep tests offline; this
    # profile exists to talk to the real one.
    m.execute('Services.prefs.clearUserPref("identity.fxaccounts.auth.uri");')
    return m


SYNC = """
const done = arguments[arguments.length - 1];
const { Weave } = ChromeUtils.importESModule("resource://services-sync/main.sys.mjs");
// A headless desktop never collects its sidebar on its own, so save it first or the Spaces
// engine has nothing new to upload.
const { ZenSessionStore } = ChromeUtils.importESModule("resource:///modules/zen/ZenSessionManager.sys.mjs");
ZenSessionStore.saveState(SessionStore.getCurrentState(true), true);
Weave.Service.sync({ why: "user" }).then(() => done({ ok: true, last: Weave.Service.lastSync?.toString?.() ?? null }), e => done({ ok: false, error: String(e) }));
"""

STATE = """
// Read from Zen's saved sidebar, not the window: Zen keeps only the active Space's tabs in the
// window and holds the other Spaces' tabs aside, so gBrowser.tabs would hide them.
const { ZenSessionStore } = ChromeUtils.importESModule("resource:///modules/zen/ZenSessionManager.sys.mjs");
ZenSessionStore.saveState(SessionStore.getCurrentState(true), true);
const data = ZenSessionStore.getSidebarData();
const win = Services.wm.getMostRecentWindow("navigator:browser");
const active = win.gZenWorkspaces.getActiveWorkspaceFromCache()?.uuid;
const folderNames = new Map((data.folders || []).map(f => [f.id, f.name]));
return (data.spaces || []).map(space => ({
  uuid: space.uuid, name: space.name, icon: space.icon ?? null, active: space.uuid === active,
  tabs: (data.tabs || []).filter(t => t.zenWorkspace === space.uuid && !t.zenIsEmpty).map(t => {
    const entry = t.entries?.[(t.index || 1) - 1] || {};
    return {
      title: t.zenStaticLabel || entry.title || "", url: entry.url || "",
      pinned: !!t.pinned, essential: !!t.zenEssential,
      folder: t.groupId ? (folderNames.get(t.groupId) ?? t.groupId) : null,
      syncId: t.zenSyncId ?? null,
    };
  }),
})).concat([{ name: "(Essentials)", tabs: (data.tabs || []).filter(t => t.zenEssential).map(t => ({
  title: t.zenStaticLabel || t.entries?.[(t.index || 1) - 1]?.title || "", syncId: t.zenSyncId ?? null })) }]);
"""


def find(m, selector, wait=30.0):
    deadline = time.time() + wait
    while True:
        try:
            found = m.send("WebDriver:FindElement", {"using": "css selector", "value": selector})
            return found["value"]
        except Exception:
            if time.time() > deadline:
                raise
            time.sleep(0.5)


def type_into(m, selector, text):
    element = find(m, selector)
    m.send("WebDriver:ElementClear", {"id": element[next(iter(element))]})
    m.send("WebDriver:ElementSendKeys", {"id": element[next(iter(element))], "text": text})


def click(m, selector):
    element = find(m, selector)
    m.send("WebDriver:ElementClick", {"id": element[next(iter(element))]})


def signin(m, email, password):
    """Mozilla's own sign-in page in a tab, filled in as a person would."""
    m.chrome("Services.wm.getMostRecentWindow('navigator:browser').gSync.openFxAEmailFirstPage('preferences');")
    time.sleep(3)
    m.set_context("content")
    # Marionette stays on the tab it started with; follow the one the page opened in.
    handles = m.send("WebDriver:GetWindowHandles")
    handles = handles.get("value", handles) if isinstance(handles, dict) else handles
    m.send("WebDriver:SwitchToWindow", {"handle": handles[-1]})
    type_into(m, "input[type=email]", email)
    click(m, "button[type=submit]")
    type_into(m, "input[type=password]", password)
    click(m, "button[type=submit]")
    time.sleep(6)
    print(m.execute("return [location.href, document.title, document.body.innerText.slice(0, 400)]"))


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "state"
    m = connect()
    if command == "state":
        print(json.dumps(m.chrome(STATE), indent=1, ensure_ascii=False))
    elif command == "sync":
        print(json.dumps(m.chrome_async(SYNC, timeout_ms=120000)))
    elif command == "eval":
        print(json.dumps(m.chrome(sys.argv[2]), indent=1, ensure_ascii=False, default=str))
    elif command == "signin":
        signin(m, sys.argv[2], sys.stdin.readline().rstrip("\n"))
    elif command == "content":
        m.set_context("content")
        print(json.dumps(m.execute(sys.argv[2]), indent=1, ensure_ascii=False, default=str))
    elif command == "evalasync":
        print(json.dumps(m.chrome_async(sys.argv[2], timeout_ms=120000), indent=1, ensure_ascii=False, default=str))
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
