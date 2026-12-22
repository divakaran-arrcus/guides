# l3vpn-lab: FRR 10.7.1 plus packet tools. Build: docker build -t l3vpn-lab - < Dockerfile
# The base is pinned by digest. Its entrypoint would start FRR's default daemons, so
# replace it with plain tini (zombie reaping); lab.sh starts FRR once a router's links are ready.
FROM quay.io/frrouting/frr:10.7.1@sha256:e995beaa50fdc9edb35eadcfefa29b7f062cc06f2b812613789b68fa541554d2

RUN apk add --no-cache tcpdump tshark

ENTRYPOINT ["/sbin/tini", "--"]
CMD ["sh"]
