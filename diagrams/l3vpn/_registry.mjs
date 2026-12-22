export const REGISTRY = {
  'topology': { kind: 'mermaid', title: "The core lab: PEs r1, r2 and r5, P routers r3, r4, r6 and r7, and two customers" },
  'route-flow': { kind: 'mermaid', title: "One route from ce1 to ce2, and one packet back" },
  'label-modes': { kind: 'mermaid', title: "VPN label allocation: per VRF, per CE and per prefix" },
  'rtc': { kind: 'mermaid', title: "RT-Constrain: the PE says which route targets it wants" },
  'hub-spoke': { kind: 'mermaid', title: "Hub and spoke: two VRFs and two route targets" },
  'ospf-loop': { kind: 'mermaid', title: "How a VPN route loops through a dual-homed OSPF site" },
  'interas': { kind: 'mermaid', title: "The second provider, joined at r4 and r8" },
  'csc': { kind: 'mermaid', title: "Carrier's carrier: a provider's VPN inside another provider's VPN" },
  'csc-signal': { kind: 'mermaid', title: "Carrier's carrier: how the CE-PE labels are normally signaled" },
  'route-chain': { kind: 'mermaid', title: "Six places a VPN route can be lost" },
};
