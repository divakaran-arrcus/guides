# Technical Guides

A collection of interactive, single-page HTML guides for networking, infrastructure, and AI engineering topics.

Each guide is a self-contained HTML file with sidebar navigation, dark/light mode toggle, and rich visual components (packet diagrams, comparison grids, tables, info boxes, and more).

## Guides

### SR-MPLS & SRv6 Core

Start here: the IS-IS control plane the rest builds on, then Segment Routing fundamentals, the VPNs that run over them, and the SRv6 data plane.

| Guide | File | Description |
|-------|------|-------------|
| IS-IS from First Principles | [isis-guide.html](isis-guide.html) | The IGP under every SR and SRv6 guide — adjacency FSM (point-to-point and LAN, DIS), LSP flooding with CSNP/PSNP and purging, SPF step-through, levels and the ATT bit, multi-topology, SR-MPLS and SRv6 uSID TLVs; a break-it ladder of eight faults plus a boss level, triage trees and a reference. Every terminal block and packet decode is a real capture from an FRR container lab kit |
| SR-MPLS Complete Guide | [sr-mpls-guide.html](sr-mpls-guide.html) | From LDP/RSVP-TE to Segment Routing — SRGB/SRLB, Prefix-SID, Adj-SID, ISIS/OSPF extensions, TI-LFA, SR-Policy, Flex-Algo, BGP-LS, L3VPN, and LDP migration |
| L3VPN from First Principles | [l3vpn-guide.html](l3vpn-guide.html) | RFC 4364 VPNs from one VRF to two providers — RD and RT, VPNv4/VPNv6, the label stack hop by hop, SR and LDP transport, label allocation, route reflectors, hub-and-spoke, extranet, BGP and OSPF loop prevention, inter-AS options A/B/C, carrier's carrier; twenty faults plus a boss level, triage trees, and a lab with a real MPLS data plane |
| SRv6 Complete Guide | [srv6-complete-guide.html](srv6-complete-guide.html) | SRv6 for SR-MPLS engineers — covers SID structure, micro-SIDs, behaviors, flavors, TI-LFA, SR-Policy, VPN, and full packet walks |
| SR-TE Policy Guide | [sr-te-policy-guide.html](sr-te-policy-guide.html) | Segment Routing Traffic Engineering — SR Policies, ODN, PCE/PCEP, constraints, flex-algo integration, BSID chaining, VPN steering, and full packet walks |

The IS-IS guide's lab kit lives in [labs/isis/](labs/isis/) and the L3VPN guide's in [labs/l3vpn/](labs/l3vpn/) — see their READMEs for building, capturing and re-checking the labs.

### SRv6 Advanced & Migration

Deeper SRv6 operations and moving an existing MPLS network onto SRv6.

| Guide | File | Description |
|-------|------|-------------|
| SRv6 Network Programming | [srv6-network-programming-guide.html](srv6-network-programming-guide.html) | Advanced SRv6 operations — uSID behaviors (uN, uA, uDT, uDX, uB6), headend encapsulation, SRv6 TE policies, cross-domain B6 chaining, SR-MPLS interworking, and 5 detailed packet walks |
| MPLS to SRv6 Migration Guide | [mpls-to-srv6-migration-guide.html](mpls-to-srv6-migration-guide.html) | SR-MPLS to SRv6 migration — coexistence models, gateway stitching, per-service migration (L3VPN, L2VPN, SR-TE), phase planning, and full packet walks |
| EVPN-VXLAN to EVPN-SRv6 Migration Guide | [evpn-vxlan-to-srv6-migration-guide.html](evpn-vxlan-to-srv6-migration-guide.html) | Moving the DC overlay data plane from VXLAN to SRv6 — comparison + migration playbook. Header math, route-type behavior across encaps (Type 1–5), 5 side-by-side packet walks, gateway/border-leaf stitching, ESI + MAC mobility across encaps, per-service cutover playbooks (L3 → IRB → L2 → multi-homing → DCI), troubleshooting, monitoring, decision matrix, cheat sheet, and glossary |

### Data Center & EVPN

Leaf-spine fabrics and the BGP EVPN control plane.

| Guide | File | Description |
|-------|------|-------------|
| BGP EVPN Guide | [bgp-evpn-guide.html](bgp-evpn-guide.html) | From VXLAN fundamentals to production L2VPN — VLANs, VXLAN packet format, BGP EVPN route types, ARP suppression, multi-homing, IRB, and full deployment walkthrough |
| DC Fabric Design Guide | [dc-fabric-design-guide.html](dc-fabric-design-guide.html) | From legacy 3-tier to modern leaf-spine — IP fabrics, VXLAN, BGP EVPN, multi-tenancy, symmetric IRB, multi-site DCI, and full packet walks |

### Systems Debugging

Finding memory bugs and slowdowns in C daemons: from a live process, from only a core, and from a convergence timeline.

| Guide | File | Description |
|-------|------|-------------|
| Memory Debugging from First Principles | [memory-debugging-guide.html](memory-debugging-guide.html) | Memory bugs in multithreaded C on Linux x86-64 — process layout, stack frames, the glibc allocator, the C memory model and locks; GDB, cores and symbols, ASan, TSan, Valgrind and rr; a ten-rung bug ladder (NULL deref to a refcount use-after-free that crashes far from its cause), each solved twice: when it reproduces and from only a core; core-to-reproducer workflow, cheat sheet, flag matrix, and glossary. Every terminal block is a real capture |
| Performance & Tracing for Network Daemons | [perf-tracing-guide.html](perf-tracing-guide.html) | Why is convergence slow? Where a thread's time goes (on-CPU, run queue, blocked), counting vs sampling vs tracing, `perf_event` and eBPF under the hood, flame graphs; the convergence timeline and latency budget as the method; a ladder of five slowdowns (hot path, lock contention, per-route syscalls, run-queue wait, a throttle that never decays) and a boss level that mixes them; shared-host tracing rules. Every terminal block and flame graph comes from a real capture |

The runnable lab kits behind every terminal block live in [labs/memory-debugging/](labs/memory-debugging/) and [labs/perf-tracing/](labs/perf-tracing/) — see each README for building, capturing and re-checking the labs.

### Packet Crafting & Testing

Building, sending and dissecting packets by hand, and testing a router with them.

| Guide | File | Description |
|-------|------|-------------|
| Scapy from First Principles | [scapy-guide.html](scapy-guide.html) | Scapy for network engineers who know the protocols — packets as Python objects, layers and `bind_layers`, fields computed at build time (`show()` vs `show2()`, an interactive byte map), dissection, packet sets and pcaps; `send` vs `sendp`, how `sr()` matches replies, sniffing and the send-before-sniff race, a TCP handshake by hand; then an IS-IS speaker built with `contrib.isis` that FRR accepts as a neighbor and installs a prefix from, written as a plain loop and as a Scapy `Automaton`, a new TLV layer, and a pytest suite against the live router. Every terminal block is a real capture |

The runnable lab kit behind every terminal block lives in [labs/scapy/](labs/scapy/) — see its README for building, capturing and re-checking the lab.

### Gen AI

From AI fundamentals to the modern agentic coding stack.

| Guide | File | Description |
|-------|------|-------------|
| Gen AI: Zero to Hero | [gen-ai-zero-to-hero-guide.html](gen-ai-zero-to-hero-guide.html) | Complete guide from AI basics to mastery — neural networks, LLMs, transformers, prompting, RAG, AI agents, Claude, Claude Code, CLAUDE.md, skills, MCP, hands-on exercises, cheat sheets, and A-Z glossary |
| Gen AI: Hero to Architect | [gen-ai-hero-to-architect-guide.html](gen-ai-hero-to-architect-guide.html) | Advanced companion to Zero to Hero — agentic coding loop, context engineering, OpenSpec, SpecKit, Superpowers, Kilo Code, Claude Code, Gemini CLI, MCP, multi-agent workflows, and a worked example shipping a CLI tool across three tools |
| Gen AI: Architect to Leader | [gen-ai-architect-to-leader-guide.html](gen-ai-architect-to-leader-guide.html) | Tool-agnostic playbook for scaling agentic coding org-wide — maturity model, people/platform/governance pillars, and the Meridian case study |
| Gen AI: Harness, Loop & Graph Engineering | [gen-ai-harness-engineering-guide.html](gen-ai-harness-engineering-guide.html) | Part 4 — the 2026 "___ engineering" terms from first principles: Agent = Model + Harness, the six harness questions, code vs. model, checkers, state, engineered loops, graphs with human gates, a failure map, self-improving harnesses, a hype decoder, and a skill audit checklist, all through the fictional `netpush` pipeline |

### For Kids

A gentle, playful guide for first-time players.

| Guide | File | Description |
|-------|------|-------------|
| Chess for Kids | [chess-for-kids-guide.html](chess-for-kids-guide.html) · [📄 printable PDF](chess-for-kids-guide.pdf) | Learn chess from scratch — board & setup, how every piece moves (with real Unicode boards), capturing, check & checkmate, stalemate/draws, castling/promotion/en passant, notation, piece values, tactics (fork/pin/skewer), opening principles, basic endgames, a first full game + Scholar's Mate trap, interactive practice puzzles, good manners, cheat sheet, and an A–Z glossary. Written simply for young kids with 💜 coach notes for older kids and parents. The HTML includes a print stylesheet (cover, table of contents, answers-at-the-back), so a fresh PDF can be re-made any time via the browser's **Print → Save as PDF** |

## Usage

Open any `.html` file directly in a browser. No build step or server required.
