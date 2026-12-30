#!/usr/bin/env python3
"""Runs the real app against a fake Splash, on free ports and with its own settings file.

Usage: python3 tests/switching.py "build/Splash Button.app/Contents/MacOS/SplashButton"
"""
import http.client
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import traceback

A, B = "maker/model-a:Q4", "maker/model-b:Q4"
here = os.path.dirname(os.path.abspath(__file__))
folder = tempfile.mkdtemp(prefix="splash button ")  # with a space, on purpose
splash = os.path.join(folder, "splash")
settings_file = os.path.join(folder, "settings.json")
failures = 0


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


PORT, SWITCH, PORT2, SWITCH2 = (free_port() for _ in range(4))


def check(ok, what, detail=""):
    global failures
    failures += not ok
    print("ok    " if ok else "FAILED", what, "" if ok else detail, flush=True)


def write_settings(**changes):
    value = {"port": PORT, "switcherPort": SWITCH, "splashPath": splash, "models": [
        {"title": "It's \"A\"", "modelID": A, "extraArguments": "--note 'two words; $(touch " + folder + "/pwned)'"},
        {"title": "B", "modelID": B}]}
    value.update(changes)
    with open(settings_file, "w") as f:
        json.dump(value, f)


def post(model, port=None, headers=None, chunked=False, **more):
    body = json.dumps({"model": model, **more}).encode()
    c = http.client.HTTPConnection("127.0.0.1", port or SWITCH, timeout=30)
    c.request("POST", "/v1/chat/completions", iter([body[:9], body[9:]]) if chunked else body,
              {"Content-Type": "application/json", **(headers or {})}, encode_chunked=chunked)
    r = c.getresponse()
    text = r.read().decode()
    return r.status, "[DONE]" in text and model in text, text


def get(path, port=None, headers=None):
    c = http.client.HTTPConnection("127.0.0.1", port or SWITCH, timeout=5)
    c.request("GET", path, headers=headers or {})
    r = c.getresponse()
    return r.status, json.loads(r.read())


def events(start=0):
    try:
        with open(os.path.join(folder, "events")) as f:
            return [" ".join(line.split()[:2]) for line in f if not line.startswith(("args", "listening"))][start:]
    except FileNotFoundError:
        return []


def wait(condition, seconds=10):
    end = time.time() + seconds
    while time.time() < end:
        try:
            if condition():
                return True
        except OSError:
            pass
        time.sleep(0.1)
    return False


def output(name="output"):
    try:
        with open(os.path.join(folder, name)) as f:
            return f.read()
    except FileNotFoundError:
        return ""


shutil.copy(os.path.join(here, "fake_splash.py"), splash)
os.chmod(splash, 0o755)
write_settings(models=[])
app = subprocess.Popen([sys.argv[1]], stdout=open(os.path.join(folder, "output"), "w"),
                       env={**os.environ, "SPLASH_BUTTON_TEST": "1", "SPLASH_BUTTON_SETTINGS": settings_file})
try:
    check(wait(lambda: "SETTINGS" in output()), "no models yet: opens the settings")
    write_settings()
    app.send_signal(signal.SIGHUP)
    check(wait(lambda: len(get("/v1/models")[1]["data"]) == 2), "lists both models with none loaded")
    check(post(A)[:2] == (200, True), "starts the model a request names")
    with open(os.path.join(folder, "events")) as f:
        line = next(x for x in f if x.startswith("args"))
    check("--note two words; $(touch" in line and not os.path.exists(folder + "/pwned"), "options reach Splash unexpanded", line)
    check(post(B)[:2] == (200, True), "switches to another model")
    models = {m["id"]: m.get("live") for m in get("/v1/models")[1]["data"]}
    check(models == {A: True, B: True}, "remembers what Splash said of a model", models)

    n, results = len(events()), {}
    calls = [("b1", B, 25), ("b2", B, 15), ("a", A, 3), ("b3", B, 3)]
    threads = [threading.Thread(target=lambda k=k, m=m, c=c: results.update({k: post(m, n=c, delay=0.05)[:2]})) for k, m, c in calls]
    for t in threads:
        t.start()
        time.sleep(0.15)
    for t in threads:
        t.join()
    order = [e for e in events(n) if e.split()[0] in ("up", "down", "done")]
    check(all(r == (200, True) for r in results.values()), "answers requests for both models at once", results)
    check(order == ["done " + B, "done " + B, "down " + B, "up " + A, "done " + A, "down " + A, "up " + B, "done " + B],
          "never cuts off an answer to switch", order)

    n = len(events())
    body = json.dumps({"model": B, "n": 200, "delay": 0.05}).encode()
    with socket.create_connection(("127.0.0.1", SWITCH)) as s:
        s.sendall(b"POST /v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: %d\r\n\r\n" % len(body) + body)
        s.recv(4096)
    check(wait(lambda: "aborted " + B in events(n), 3), "a client that hangs up stops the answer", events(n))

    direct = {}
    t = threading.Thread(target=lambda: direct.update(r=post(B, port=PORT, n=25, delay=0.05)[:2]))
    t.start()
    time.sleep(0.2)
    switched = post(A)[:2]
    t.join()
    check(direct["r"] == switched == (200, True), "waits for an answer in the browser chat", (direct, switched))

    check(post("no/such")[0] == 404, "passes an unknown model on to Splash")
    check(get("/v1/models", headers={"Host": "example.com"})[0] == 403, "refuses another host name")
    check(post(A, headers={"Origin": "https://example.com"})[0] == 403, "refuses a web page from elsewhere")
    check(all(post(A, headers={"Origin": o})[0] == 403 for o in ("null", "", "example.com")), "refuses a web page that hides where it is from")
    check(all(post(A, headers={"Origin": o})[0] == 200 for o in (f"http://localhost:{SWITCH}", "http://127.0.0.1:3000", "chrome-extension://abc")),
          "accepts local pages and browser extensions")

    docker = {"Host": f"host.docker.internal:{SWITCH}"}
    check(get("/v1/models", headers=docker)[0] == 403, "refuses the host name of containers by default")
    n = len(events())
    write_settings(switcherHosts="other.internal, Host.Docker.Internal")
    app.send_signal(signal.SIGHUP)
    check(wait(lambda: get("/v1/models", headers=docker)[0] == 200), "accepts a host name from the settings")
    check(events(n) == [], "a new host name does not restart the model", events(n))
    check(get("/v1/models", headers={"Host": "HOST.docker.internal"})[0] == 200, "host names match in any case, with or without a port")
    check(all(get("/v1/models", headers={"Host": h})[0] == 403 for h in
              ("example.com", "docker.internal", "x.host.docker.internal", "host.docker.internal.example.com", "")), "refuses other host names still")
    check(all(post(A, headers={**docker, "Origin": o})[0] == 403 for o in
              ("https://example.com", f"http://host.docker.internal:{SWITCH}")), "refuses web pages, also from an accepted host name")
    subprocess.run(["pkill", "-INT", "-f", splash + " serve"])
    check(wait(lambda: any(e.startswith("down") for e in events(n))), "the model stops")
    time.sleep(1)
    n = len(events())
    check(post(B, headers=docker)[:2] == (200, True) and "up " + B in events(n), "starts a model for an accepted host name", events(n))
    write_settings()
    app.send_signal(signal.SIGHUP)
    check(wait(lambda: get("/v1/models", headers=docker)[0] == 403), "a removed host name is refused again")

    check(post(A, chunked=True)[:2] == (200, True) and post(A, pad="x" * 20_000_000)[:2] == (200, True), "takes chunked and large requests")

    n = len(events())
    write_settings(port=PORT2, switcherPort=SWITCH2, maxMemory="24G")
    app.send_signal(signal.SIGHUP)
    check(wait(lambda: get("/health", port=PORT2)[0] == 200), "new port: restarts the model there", events(n))
    check(events(n) == ["down " + A, "up " + A], "new port: stops the one on the old port", events(n))
    check(post(A, port=SWITCH2)[:2] == (200, True), "new switching port works")
    try:
        get("/v1/models", port=SWITCH)
        check(False, "old switching port is closed")
    except OSError:
        check(True, "old switching port is closed")

    running, most = 0, 0
    for e in events():
        running += {"up": 1, "down": -1}.get(e.split()[0], 0)
        most = max(most, running)
    check(most == 1, "never runs two models at once", most)

    open(os.path.join(folder, "fail"), "w").close()
    status, _, text = post(B, port=SWITCH2)
    check(status == 503 and "failed to start" in text, "reports a model that does not start", (status, text))
    check(wait(lambda: "told to fail" in output(), 3), "shows the error Splash wrote")
    os.remove(os.path.join(folder, "fail"))
    with socket.socket() as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        s.bind(("127.0.0.1", PORT2))
        s.listen()
        status, _, text = post(B, port=SWITCH2)
        check(status == 503 and "in use" in text, "reports a port in use", (status, text))
except Exception:
    failures += 1
    traceback.print_exc()
finally:
    app.terminate()
    subprocess.run(["pkill", "-INT", "-f", splash + " serve"])
    time.sleep(0.5)
    if failures:
        for name in ("output", "events", "splash.log"):
            print(f"--- {name}\n{output(name)}")
    shutil.rmtree(folder)
print("switching: all passed" if not failures else f"switching: {failures} failed")
sys.exit(bool(failures))
