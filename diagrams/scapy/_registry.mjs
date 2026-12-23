export const REGISTRY = {
  'topology': { kind: 'mermaid', title: 'The lab topology: the Scapy host s1 on a LAN with r1, and r1 point-to-point to r2' },
  'sr-sequence': { kind: 'mermaid', title: 'What sr() does: open the receive socket, then send from a thread, match each reply to a request with hashret and answers, and stop when all are answered or the timeout after the last send runs out' },
  'lan-adjacency': { kind: 'mermaid', title: 'The LAN adjacency between the Scapy speaker and r1: hellos until each lists the other, then CSNP, PSNP and LSPs' },
  'automaton': { kind: 'mermaid', title: 'The speaker as a Scapy Automaton: states DOWN, INIT, UP and END, with the conditions that move between them' },
};
