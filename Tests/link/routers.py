#!/usr/bin/env python3
"""Two phones behind pretend home routers, with a pretend internet between them. Needs Linux, root, iproute2, iptables and miniupnpd.
Run as: routers.py <the built test_wire> <a test game>"""
import os, subprocess, sys, tempfile, time
wire, rom = map(os.path.abspath, sys.argv[1:3])
def sh(c, ok=False): return subprocess.run(c, shell=True, check=not ok, stdout=subprocess.DEVNULL if ok else None, stderr=subprocess.DEVNULL if ok else None)
def ns(n, c, ok=False): return sh(f"ip netns exec {n} sh -c '{c}'", ok)
NAMES = ["net", "r1", "r2", "p1", "p2"]
STUN = '''
import socket,struct,sys,threading
def go(ip,port):
    s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.bind((ip,port))
    while 1:
        d,a=s.recvfrom(600)
        if len(d)<20: continue
        x=bytes(p^q for p,q in zip(socket.inet_aton(a[0]),d[4:8])); s.sendto(b"\\1\\1\\0\\x0c"+d[4:20]+b"\\0\\x20\\0\\x08\\0\\1"+struct.pack(">H",a[1]^0x2112)+x,a)
threading.Thread(target=go,args=("5.0.1.254",3478)).start(); go("5.0.2.254",3478)
'''
procs = []
def down():
    for p in procs: p.kill()
    procs.clear()
    for n in NAMES: sh(f"ip netns del {n}", True)
def router(i, kind, six):
    r, p = f"r{i}", f"p{i}"
    if six: ns(r, "sysctl -qw net.ipv6.conf.all.forwarding=1; ip6tables -P FORWARD DROP; ip6tables -A FORWARD -i lan -j ACCEPT; ip6tables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT")
    ns(r, f"sysctl -qw net.ipv4.ip_forward=1; iptables-legacy -P INPUT DROP; iptables-legacy -A INPUT -i lan -j ACCEPT; iptables-legacy -A INPUT -i lo -j ACCEPT; iptables-legacy -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT; iptables-legacy -P FORWARD DROP; iptables-legacy -A FORWARD -i lan -j ACCEPT; iptables-legacy -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT; true")
    ns(r, "iptables-legacy -t nat -A POSTROUTING -o wan -p udp -j MASQUERADE " + ("--random-fully" if "strict" in kind else ""))
    if "door" in kind:
        ns(r, "iptables-legacy -t nat -N MINIUPNPD; iptables-legacy -t nat -A PREROUTING -i wan -j MINIUPNPD; iptables-legacy -t nat -N MINIUPNPD-POSTROUTING; iptables-legacy -t nat -A POSTROUTING -o wan -j MINIUPNPD-POSTROUTING; iptables-legacy -N MINIUPNPD; iptables-legacy -A FORWARD -i wan -j MINIUPNPD; iptables-legacy -t mangle -N MINIUPNPD; iptables-legacy -t mangle -A PREROUTING -j MINIUPNPD")
        c = f"/tmp/upnp{i}.conf"
        open(c, "w").write(f"ext_ifname=wan\nlistening_ip=lan\nport=5000\nenable_natpmp={'yes' if 'pmp' in kind else 'no'}\nenable_upnp={'yes' if 'upnp' in kind else 'no'}\nsecure_mode=yes\nsystem_uptime=yes\nuuid=fc4ec57e-b051-11db-88f8-0060085db3f{i}\nallow 1024-65535 0.0.0.0/0 1024-65535\ndeny 0-65535 0.0.0.0/0 0-65535\n")
        procs.append(subprocess.Popen(["ip", "netns", "exec", r, "miniupnpd", "-d", "-f", c, "-P", f"/tmp/upnp{i}.pid"], stdout=open(f"/tmp/upnp{i}.log", "w"), stderr=subprocess.STDOUT))
def up(k1, k2, six=False):
    down()
    for n in NAMES: sh(f"ip netns add {n}"); ns(n, "ip link set lo up")
    for i in (1, 2):
        sh(f"ip link add wan netns r{i} type veth peer name w{i} netns net"); sh(f"ip link add lan netns r{i} type veth peer name wlan0 netns p{i}")
        ns("net", f"ip addr add 5.0.{i}.254/24 dev w{i}; ip link set w{i} up"); ns(f"r{i}", f"ip addr add 5.0.{i}.1/24 dev wan; ip link set wan up; ip route add default via 5.0.{i}.254; ip addr add 192.168.1.1/24 dev lan; ip link set lan up")
        ns(f"p{i}", "ip addr add 192.168.1.20/24 dev wlan0; ip link set wlan0 up; ip route add default via 192.168.1.1")
        if six:
            ns("net", f"ip -6 addr add 2a00:{i}::fe/64 dev w{i} nodad; sysctl -qw; ip -6 route add 2a00:{i}1::/64 via 2a00:{i}::1")
            ns(f"r{i}", f"ip -6 addr add 2a00:{i}::1/64 dev wan nodad; ip -6 addr add 2a00:{i}1::1/64 dev lan nodad; ip -6 route add default via 2a00:{i}::fe")
            ns(f"p{i}", f"ip -6 addr add 2a00:{i}1::20/64 dev wlan0 nodad; ip -6 route add default via 2a00:{i}1::1")
    ns("net", "sysctl -qw net.ipv4.ip_forward=1")
    procs.append(subprocess.Popen(["ip", "netns", "exec", "net", "python3", "-c", STUN]))
    router(1, k1, six); router(2, k2, six); time.sleep(1.5)
bad = 0
def go(what, k1, k2, reply, expect, six=False, gw="192.168.1.1", wait=9000):
    global bad
    up(k1, k2, six)
    d = tempfile.mkdtemp()
    ph = [subprocess.Popen(["ip", "netns", "exec", f"p{i}", wire, rom, r, d, gw, "5.0.1.254:3478,5.0.2.254:3478", str(int(reply)), str(wait), "x"], stdout=subprocess.PIPE, text=True) for i, r in ((1, "host"), (2, "join"))]
    out = [p.communicate(timeout=90)[0] for p in ph]
    yes = all("CONNECTED" in o for o in out) and all("played" in o and "sum 00000000" not in o for o in out)
    sums = {o.split("sum ")[1][:8] for o in out if "sum " in o}
    good = yes == expect and len(sums) <= 1
    left = subprocess.run("ip netns exec r1 iptables-legacy -t nat -S MINIUPNPD; ip netns exec r2 iptables-legacy -t nat -S MINIUPNPD", shell=True, capture_output=True, text=True).stdout.count("DNAT")
    if left: good = False
    bad += not good
    print(("ok   " if good else "FAIL ") + what, "->", "connected" if yes else "no way through", f"(doors left open: {left})"); print("       " + " | ".join(x for o in out for x in o.strip().split("\n")), flush=True)
try:
    go("host's router opens a door (NAT-PMP), one link", "door pmp", "plain", False, True)
    go("host's router opens a door (UPnP), one link", "door upnp", "plain", False, True)
    go("host's door, joiner on mobile data, one link", "door upnp", "strict", False, True)
    go("ordinary routers, one link", "plain", "plain", False, False)
    go("ordinary routers, reply sent back", "plain", "plain", True, True)
    go("joiner's router opens a door, host on mobile data, reply sent back", "strict", "door upnp", True, True)
    go("mobile data at both ends, reply sent back", "strict", "strict", True, False)
    if os.path.exists("/proc/net/if_inet6"): go("mobile data at both ends but newer addresses, reply sent back", "strict", "strict", True, True, six=True)
    else: print("skip newer addresses: this machine has no IPv6")
    go("router's address not known", "door upnp", "plain", False, True, gw="")
finally: down()
print("ROUTER CHECKS FAILED" if bad else "all router checks passed"); sys.exit(bad != 0)
