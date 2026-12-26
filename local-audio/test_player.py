import os, pathlib, subprocess, json, select, time, tempfile, sys, shutil
root=pathlib.Path(__file__).resolve().parent.parent
test_dir=tempfile.mkdtemp(prefix="dux-local-test-")
env=dict(os.environ,DUX_LOCAL_TEST="1",DUX_LOCAL_TEST_MPRIS="0",DUX_LOCAL_STATE_DIR=test_dir)
p=subprocess.Popen(["node",str(root/"local-audio"/"player.cjs")],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=False,bufsize=0,env=env)
buf=b""
states=[]
def send(action,**args):
    if action in ("remove", "move", "playIndex"):
        args.setdefault("queueRevision", states[-1]["queueRevision"])
    if action == "selectSearchResult":
        args.setdefault("resultsRevision", states[-1]["resultsRevision"])
    p.stdin.write((json.dumps(dict(action=action,**args))+"\n").encode())
    p.stdin.flush()
def until(predicate,seconds=12):
    global buf
    end=time.monotonic()+seconds
    while time.monotonic()<end:
        if b"\n" in buf:
            line,buf=buf.split(b"\n",1)
            state=json.loads(line)
            states.append(state)
            if predicate(state):return state
            continue
        if select.select([p.stdout],[],[],.25)[0]:
            block=os.read(p.stdout.fileno(),65536)
            if not block:break
            buf+=block
    raise AssertionError("predicate timed out: "+json.dumps(states[-5:]))
try:
    until(lambda s:s["type"]=="state")
    send("testImport",tracks=[dict(url=str(root/"test-local-a.ogg"),title="Fixture A"),dict(url=str(root/"test-local-b.ogg"),title="Fixture B")])
    until(lambda s:s["pos"]==0 and not s["idle"] and not s["busy"])
    until(lambda s:s["pos"]==1 and not s["idle"])
    until(lambda s:s["idle"] and s["pos"]==-1)
    assert p.poll() is None
    send("savePlaylist",name="Synthetic")
    until(lambda s:"Synthetic" in s["playlists"])
    send("playIndex",index=1)
    until(lambda s:s["pos"]==1 and not s["idle"])
    send("toggle")
    until(lambda s:s["paused"])
    send("toggle")
    until(lambda s:not s["paused"])
    send("clear")
    until(lambda s:not s["queue"] and s["idle"])
    print("PASS: local import, first->next, end->idle (helper remains), save, index play, pause/resume, clear")
finally:
    if p.poll() is None:
        send("shutdown")
        try:p.wait(timeout=5)
        except subprocess.TimeoutExpired:p.terminate()
    err=p.stderr.read()
    if err:print(err.decode()[:1000],file=sys.stderr)
    shutil.rmtree(test_dir,ignore_errors=True)
