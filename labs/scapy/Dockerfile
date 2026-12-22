# scapy-lab: FRR 10.7.1, packet tools, and a Python venv with Scapy and pytest.
# Build: docker build -t scapy-lab - < Dockerfile
# The base is pinned by digest. Its entrypoint would start FRR's default daemons, so replace it
# with plain tini (zombie reaping); lab.sh starts one FRR instance per router namespace.
FROM quay.io/frrouting/frr:10.7.1@sha256:e995beaa50fdc9edb35eadcfefa29b7f062cc06f2b812613789b68fa541554d2

RUN apk add --no-cache tcpdump tshark iptables python3
# Scapy and pytest live in their own venv, pinned to exact releases.
RUN python3 -m venv /opt/venv && /opt/venv/bin/pip install --no-cache-dir scapy==2.8.0 pytest==9.2.0

ENTRYPOINT ["/sbin/tini", "--"]
CMD ["sh"]
