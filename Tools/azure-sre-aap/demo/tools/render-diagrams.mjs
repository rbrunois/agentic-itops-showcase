import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..', 'assets');
const check = process.argv.includes('--check');
const colors = {
  azure: ['#29b6f6', '#14151a'],
  redhat: ['#ef5350', '#14151a'],
  workload: ['#66bb6a', '#14151a'],
  guard: ['#ab47bc', '#14151a'],
  neutral: ['#9e9e9e', '#14151a'],
};
const box = (id, x, y, w, h, text, color = 'azure', planned = true) =>
  ({ id, x, y, w, h, text, color, planned });
const group = (id, x, y, w, h, text) => ({ id, x, y, w, h, text, group: true });
const edge = (from, to, points, text, x, y) => ({ from, to, points, text, x, y });

const shared = [
  group('shared', 40, 150, 1520, 190, 'SHARED | one private hub | AAP + SRE Agent private MCP path'),
  box('agent', 80, 200, 400, 100, 'Azure SRE Agent\nRead-only Azure + scoped AAP tools', 'azure', false),
  box('mcp', 600, 200, 340, 100, 'Red Hat MCP server\nPrivate HTTPS; gateway tokens', 'redhat', false),
  box('aap', 1060, 200, 440, 100, 'Red Hat AAP 2.7\nApproved templates + job audit', 'redhat', false),
];
const sharedEdges = [
  edge('agent', 'mcp', [[480, 250], [600, 250]], 'TLS 8448', 540, 226),
  edge('mcp', 'aap', [[940, 250], [1060, 250]], 'TLS 443', 1000, 226),
];

const diagrams = [
  {
    name: 'architecture', title: 'SRE Agent decides | Red Hat AAP executes',
    subtitle: 'Standalone / one workload subscription / one dedicated RG | foundation, AAP + MCP, SRE Agent, scenarios A and B',
    nodes: [
      box('presenter', 70, 80, 230, 60, 'Presenter browser', 'neutral', false),
      { ...group('rg', 20, 140, 1560, 740, 'Dedicated lab RG | shared, web and disk are logical scopes'), labelX: 400 },
      { ...group('shared', 40, 180, 1520, 370, 'SHARED | private hub and DNS; no VM public IPs'), labelX: 400 },
      box('bastion', 70, 230, 230, 90, 'Azure Bastion Basic\nHTTPS from Internet tag', 'azure', false),
      box('jump', 70, 400, 230, 90, 'Private Windows jumpbox\nBrowser / admin tools', 'azure', false),
      box('aap', 390, 230, 250, 90, 'AAP 2.7 on aap01\nApproved job templates', 'redhat', false),
      box('vault', 390, 400, 250, 90, 'Private Key Vault\noperator RBAC assigned', 'azure', false),
      box('mcp', 750, 230, 250, 90, 'MCP server on mcp01\nPrivate HTTPS 8448', 'redhat', false),
      box('monitor', 750, 400, 250, 90, 'Log Analytics + alerts\nAMA on scenario hosts', 'azure', false),
      box('agent', 1190, 230, 320, 90, 'Azure SRE Agent (Review)\nVNet egress via snet-sre-agent', 'azure', false),
      box('outbound', 1190, 400, 320, 90, 'Shared hub NAT egress\nScenario tiers are hub subnets', 'neutral', false),
      group('web', 40, 590, 740, 250, 'WEB | snet-web | scenario A'),
      box('webvm', 80, 670, 660, 100, 'Internal Standard LB + /health\nstorefront-web-01 / -02', 'workload', false),
      group('disk', 820, 590, 740, 250, 'DISK | snet-orders | scenario B'),
      box('diskvm', 860, 670, 660, 100, 'orders-app-01 / contoso-orders\n4 GiB log disk; alert above 90%', 'workload', false),
    ],
    edges: [
      edge('presenter', 'bastion', [[185, 140], [185, 230]], 'HTTPS 443', 250, 210),
      edge('bastion', 'jump', [[185, 320], [185, 400]], 'RDP 3389', 245, 360),
      edge('jump', 'aap', [[300, 445], [345, 445], [345, 275], [390, 275]], 'UI 443', 340, 350),
      edge('agent', 'mcp', [[1190, 275], [1000, 275]], 'Private HTTPS 8448', 1095, 245),
      edge('mcp', 'aap', [[750, 275], [640, 275]], 'HTTPS 443', 695, 245),
      edge('aap', 'vault', [[515, 320], [515, 400]], 'Secrets 443', 575, 360),
      edge('monitor', 'agent', [[1000, 445], [1100, 445], [1100, 300], [1190, 300]], 'KQL / metrics / alerts', 1130, 365),
      edge('aap', 'webvm', [[640, 300], [690, 300], [690, 565], [280, 565], [280, 670]], 'SSH 22', 390, 575),
      edge('aap', 'diskvm', [[690, 565], [1190, 565], [1190, 670]], 'SSH 22', 1235, 650),
    ],
  },
  {
    name: 'foundation', title: 'Foundation | Bastion to private jumpbox',
    subtitle: 'Bastion browser access to a private jumpbox; private Key Vault; NAT egress only | AAP hosts and SRE Agent: see aap-platform diagram',
    nodes: [
      box('presenter', 70, 160, 340, 100, 'Presenter Azure portal\nHTTPS 443; Entra sign-in', 'neutral', false),
      { ...group('rg', 40, 350, 1520, 500, 'rg-contoso-sre-aap-swc | standalone workload subscription'), labelX: 600 },
      box('bastion', 70, 440, 340, 110, 'bas-contoso-sre-aap\nBastion Basic / public ingress', 'azure', false),
      box('jump', 620, 440, 420, 110, 'vm-contoso-sre-aap-jump\nPrivate NIC / Trusted Launch', 'azure', false),
      box('nat', 620, 680, 420, 110, 'ng-contoso-sre-aap-hub\nOutbound only; no inbound listener', 'azure', false),
      box('vault', 1170, 440, 340, 110, 'Private Key Vault\nPrivate endpoint / operator RBAC', 'azure', false),
      box('dns', 1170, 680, 340, 110, 'Azure Private DNS\nprivatelink.vaultcore.azure.net', 'azure', false),
      box('internet', 620, 160, 420, 100, 'Azure portal / updates / registries\nPublic managed-service endpoints', 'neutral', false),
    ],
    edges: [
      edge('presenter', 'bastion', [[240, 260], [240, 440]], 'TLS 443', 310, 310),
      edge('bastion', 'jump', [[410, 495], [620, 495]], 'Private RDP 3389', 515, 460),
      edge('jump', 'vault', [[1040, 495], [1170, 495]], 'TLS 443', 1105, 460),
      edge('jump', 'nat', [[830, 550], [830, 680]], 'Approved egress', 930, 620),
      edge('nat', 'internet', [[620, 735], [520, 735], [520, 210], [620, 210]], 'Explicit NAT', 510, 600),
      edge('dns', 'vault', [[1340, 680], [1340, 550]], 'Private resolution', 1430, 620),
    ],
  },
  {
    name: 'aap-platform', title: 'AAP platform | private hosts, trusted HTTPS',
    subtitle: "RHEL 9.9 VMs (key-only SSH, no public IPs), Let's Encrypt wildcard; AAP 2.7 + MCP server; SRE Agent on its own subnet",
    nodes: [
      { ...group('rg', 40, 110, 1520, 640, 'rg-contoso-sre-aap-swc | hub VNet 10.42.0.0/16'), labelX: 560 },
      group('snetjump', 70, 160, 420, 240, 'snet-jump 10.42.1.0/27'),
      box('jump', 100, 220, 360, 120, 'Private Windows jumpbox\nBrowser + SSH\nApproved access via Bastion', 'azure', false),
      group('snetaap', 540, 160, 990, 260, 'snet-aap 10.42.2.0/27 | NSG: jumpbox, intra-subnet, SRE subnet to MCP 8448'),
      box('aap', 580, 220, 380, 140, 'aap.<your-zone> | 10.42.2.4\nE4s v5 | AAP 2.7 growth\nGateway HTTPS 443', 'redhat', false),
      box('mcp', 1110, 220, 380, 140, 'mcp.<your-zone> | 10.42.2.5\nD4s v5 | dedicated MCP\nHTTPS 8448', 'redhat', false),
      box('privdns', 100, 470, 360, 100, 'Private DNS lab.contoso.example\naap / mcp A records\nLinked to hub VNet', 'azure', false),
      box('nat', 580, 470, 380, 100, 'ng-contoso-sre-aap-hub\nShared NAT egress', 'azure', false),
      box('agent', 1110, 470, 380, 100, 'sre-contoso-sre-aap\nsnet-sre-agent 10.42.3.0/27\nAzureVNet egress; Review mode', 'azure', false),
      box('vault', 100, 620, 360, 100, 'Private Key Vault\naap-ssh-private-key\nProtected credential storage', 'azure', false),
      box('pubdns', 1110, 620, 380, 100, 'Public DNS lab.contoso.example\nACME TXT records only\nWriter: aap01 identity', 'azure', false),
      box('internet', 580, 790, 380, 90, "Let's Encrypt, RHUI, Red Hat CDN\nOutbound HTTPS only", 'neutral', false),
      box('parentdns', 1110, 790, 380, 90, 'Operator-controlled parent DNS\nDelegate your lab zone to Azure DNS', 'neutral', false),
    ],
    edges: [
      edge('jump', 'aap', [[460, 280], [580, 280]], 'SSH 22 / UI 443', 520, 256),
      edge('aap', 'mcp', [[960, 260], [1110, 260]], 'Installer SSH 22', 1035, 240),
      edge('mcp', 'aap', [[1110, 330], [960, 330]], 'Gateway API 443', 1035, 355),
      edge('aap', 'nat', [[770, 360], [770, 470]], 'dnf / ACME / ARM 443', 880, 445),
      edge('nat', 'internet', [[770, 570], [770, 790]], 'NAT egress', 840, 690),
      edge('agent', 'mcp', [[1300, 470], [1300, 360]], 'TLS 8448 (MCP only)', 1385, 445),
      edge('parentdns', 'pubdns', [[1300, 790], [1300, 720]], 'NS delegation', 1385, 765),
    ],
  },
  {
    name: 'web', title: 'A | Contoso Storefront | pre-approved repair',
    subtitle: 'Internal LB, two RHEL web servers, AMA syslog, Sev 1 alert | demo variants: nginx moved to port 8008, firewalld blocks HTTP',
    nodes: [
      ...shared,
      group('web', 40, 390, 1520, 470, 'WEB | snet-web 10.42.5.0/27'),
      box('lb', 80, 470, 380, 100, 'lbi-...-web | storefront 10.42.5.10\nHTTP 80; probe GET /health', 'azure', false),
      box('webvm', 80, 690, 380, 100, 'storefront-web-01 / -02\nnginx + firewalld + SELinux', 'workload', false),
      box('probe', 600, 470, 340, 100, 'Health probe status metric\nAlert: all backends < 25 for 1 min', 'azure', false),
      box('monitor', 600, 690, 340, 100, 'Log Analytics (Syslog)\nnginx errors / firewall REJECT', 'azure', false),
      box('fix', 1060, 470, 440, 100, 'STANDARD / svc-sre-std\nRestore config OR firewall', 'guard', false),
      box('evidence', 1060, 690, 440, 100, 'RCA: queries + signals + job IDs\nVerify Azure recovery, not job status', 'neutral', false),
    ],
    edges: [
      ...sharedEdges,
      edge('aap', 'fix', [[1280, 300], [1280, 470]], 'Approved job / SSH 22', 1380, 370),
      edge('fix', 'webvm', [[1060, 520], [1010, 520], [1010, 825], [270, 825], [270, 790]], 'One matching repair; no blind restart', 640, 840),
      edge('probe', 'lb', [[600, 520], [460, 520]], 'Metric', 555, 495),
      edge('lb', 'webvm', [[270, 570], [270, 690]], '/health / HTTP 80', 370, 630),
      edge('webvm', 'monitor', [[460, 740], [600, 740]], 'AMA / TLS 443', 530, 710),
      edge('monitor', 'agent', [[600, 760], [510, 760], [510, 320], [280, 320], [280, 300]], 'Alert / KQL', 565, 445),
      edge('monitor', 'evidence', [[940, 740], [1060, 740]], 'Verification', 1000, 710),
    ],
  },
  {
    name: 'disk', title: 'B | Contoso Orders | approval before cleanup',
    subtitle: 'orders-app-01, 4 GiB log disk, disk counters, Sev 2 alert | the agent finds the cause; the human picks; AAP deletes after one approval',
    nodes: [
      ...shared,
      group('disk', 40, 390, 1520, 470, 'DISK | snet-orders 10.42.6.0/27 | SSH only from AAP and the jumpbox'),
      box('api', 80, 470, 380, 100, 'orders-app-01 10.42.6.4 / contoso-orders\nINFO; DEBUG = cache dump + traces', 'workload', false),
      box('volume', 80, 690, 380, 100, '4 GiB log disk /var/log/contoso-orders\ncurrent | rotated | audit/ | debug/', 'workload', false),
      box('standard', 600, 470, 340, 100, 'DIAG / svc-sre-std\nInspect disk usage (read-only, any path)', 'guard', false),
      box('monitor', 600, 690, 340, 100, 'Perf % Used Space (30 s)\nLog alert above 90% (Sev 2)', 'azure', false),
      box('normal', 1060, 470, 440, 100, 'NORMAL / svc-sre-normal\naap-normal-changes | chosen paths only', 'guard', false),
      box('preview', 1060, 690, 440, 100, 'Root cause + numbered list; human picks\nOne approval prompt per delete', 'neutral', false),
    ],
    edges: [
      ...sharedEdges,
      edge('aap', 'normal', [[1280, 300], [1280, 470]], 'Approved job / SSH 22', 1380, 370),
      edge('standard', 'api', [[600, 520], [460, 520]], 'SSH 22', 530, 490),
      edge('api', 'volume', [[270, 570], [270, 690]], 'Local fill safety guard', 375, 630),
      edge('volume', 'monitor', [[460, 740], [600, 740]], 'AMA / TLS 443', 530, 710),
      edge('monitor', 'agent', [[600, 760], [510, 760], [510, 320], [280, 320], [280, 300]], 'Alert / KQL', 565, 445),
      edge('preview', 'normal', [[1280, 690], [1280, 570]], 'Human approval', 1380, 630),
      edge('normal', 'volume', [[1500, 520], [1530, 520], [1530, 825], [270, 825], [270, 790]], 'Chosen paths only; verify usage below 90% in Azure', 960, 840),
    ],
  },
  {
    name: 'governance', title: 'Governance | permissions enforce the boundary',
    subtitle: 'svc-sre-std: DIAG + STANDARD only | svc-sre-normal: Delete paths only, one approval per launch | ad-hoc and other templates refused',
    nodes: [
      group('agentboundary', 40, 170, 480, 650, 'AZURE SRE AGENT'),
      box('read', 80, 240, 400, 110, 'Read-only ARM / KQL / metrics\nNo SSH, Run Command or VM writes', 'azure', false),
      box('webagent', 80, 450, 400, 110, 'web-responder / Autonomous\naap-job-management only', 'guard', false),
      box('review', 80, 660, 400, 110, 'disk-responder / Review\nHuman picks; one approval per delete', 'guard', false),
      group('gateway', 560, 170, 480, 650, 'SEPARATE TOKENS + TOOL POLICIES'),
      box('std', 600, 450, 400, 110, 'aap-job-management / svc-sre-std\nDIAG + reversible STANDARD', 'guard', false),
      box('normal', 600, 660, 400, 110, 'aap-normal-changes / svc-sre-normal\nLaunch requires approval', 'guard', false),
      box('no', 600, 240, 400, 110, 'No public MCP fallback\nNo auto-elevation / OBO workaround', 'neutral', false),
      group('aapboundary', 1080, 170, 480, 650, 'AAP RBAC + JOB AUDIT'),
      box('separate', 1120, 240, 400, 110, 'Presenter RESET / CHANGE templates\nNot launchable by the agents', 'redhat', false),
      box('jobsstd', 1120, 450, 400, 110, 'Evidence / inspect disk / config /\nfirewall / log level INFO', 'redhat', false),
      box('jobsnormal', 1120, 660, 400, 110, 'Delete paths chosen by the human\nDeny or no approval => no job launched', 'redhat', false),
    ],
    edges: [
      edge('webagent', 'std', [[480, 505], [600, 505]], 'Allowed', 540, 475),
      edge('std', 'jobsstd', [[1000, 505], [1120, 505]], 'RBAC', 1060, 475),
      edge('review', 'normal', [[480, 715], [600, 715]], 'Approve', 540, 685),
      edge('normal', 'jobsnormal', [[1000, 715], [1120, 715]], 'RBAC', 1060, 685),
    ],
  },
];

const xml = value => String(value).replace(/[&<>"']/g, c =>
  ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&apos;' })[c]);

function textSvg(text, x, y, size = 17, anchor = 'middle') {
  return `<text x="${x}" y="${y}" font-family="Segoe UI, Helvetica, Arial, sans-serif" font-size="${size}" text-anchor="${anchor}" fill="#e6e6e6"${size >= 24 ? ' font-weight="600"' : ''}>${
    text.split('\n').map((line, i) => `<tspan x="${x}" dy="${i ? size * 1.5 : 0}">${xml(line)}</tspan>`).join('')
  }</text>`;
}
function makeSvg(d) {
  const containers = d.nodes.filter(n => n.group).map(n =>
    `<rect x="${n.x}" y="${n.y}" width="${n.w}" height="${n.h}" rx="6" fill="#2a2c35" stroke="#6b6f7a" stroke-width="1.2"/>` +
    textSvg(n.text, n.labelX ?? n.x + 16, n.y + 28, 16, 'start'));
  const edges = d.edges.map(e =>
    `<polyline points="${e.points.map(p => p.join(',')).join(' ')}" fill="none" stroke="#29b6f6" stroke-width="2.2" stroke-linejoin="round" marker-end="url(#arrow)"/>` +
    `<text x="${e.x}" y="${e.y}" text-anchor="middle" font-family="Segoe UI, Helvetica, Arial, sans-serif" font-size="15" fill="#f0f0f0" stroke="#2a2c35" stroke-width="6" paint-order="stroke">${xml(e.text)}</text>`);
  const nodes = d.nodes.filter(n => !n.group).map(n => {
    const [stroke, fill] = colors[n.color];
    return `<rect x="${n.x}" y="${n.y}" width="${n.w}" height="${n.h}" rx="4" fill="${fill}" stroke="${stroke}" stroke-width="1.4"${n.planned ? ' stroke-dasharray="7 4"' : ''}/>` +
      textSvg(n.text, n.x + n.w / 2, n.y + n.h / 2 - (n.text.includes('\n') ? 8 : -6));
  });
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="900" viewBox="0 0 1600 900" role="img" aria-labelledby="title description">
<title id="title">${xml(d.title)}</title><desc id="description">${xml(d.subtitle)}</desc>
<defs><marker id="arrow" markerWidth="10" markerHeight="8" refX="9" refY="4" orient="auto" markerUnits="userSpaceOnUse"><path d="M0,0 L10,4 L0,8 Z" fill="#29b6f6"/></marker></defs>
<rect width="1600" height="900" rx="8" fill="#1e1f26"/>
${textSvg(d.title, 800, 34, 26)}
${textSvg(d.subtitle, 800, 68, 15)}
${containers.join('\n')}
${edges.join('\n')}
${nodes.join('\n')}
</svg>\n`;
}
function makeExcalidraw(d) {
  const elements = [];
  function text(id, value, x, y, width, size = 16, containerId = null) {
    elements.push({
      id, type: 'text', x, y, width, height: size * 2.5 * value.split('\n').length,
      text: value, originalText: value, fontSize: size, fontFamily: 2,
      strokeColor: '#e6e6e6', backgroundColor: 'transparent', angle: 0,
      opacity: 100, textAlign: containerId ? 'center' : 'left',
      verticalAlign: containerId ? 'middle' : 'top', containerId, lineHeight: 1.25,
    });
  }
  text('title', d.title, 40, 20, 1500, 24);
  text('subtitle', d.subtitle, 40, 55, 1500, 14);
  for (const n of d.nodes) {
    const [stroke, fill] = colors[n.color ?? 'neutral'];
    elements.push({
      id: n.id, type: 'rectangle', x: n.x, y: n.y, width: n.w, height: n.h,
      angle: 0, strokeColor: n.group ? '#6b6f7a' : stroke, backgroundColor: n.group ? '#2a2c35' : fill,
      fillStyle: 'solid', strokeStyle: n.planned ? 'dashed' : 'solid', strokeWidth: 2,
      roughness: 0, opacity: 100, roundness: { type: 3 },
      boundElements: n.group ? [] : [{ id: `${n.id}-text`, type: 'text' }],
    });
    text(`${n.id}-text`, n.text, n.labelX ?? n.x + 12, n.y + (n.group ? 8 : 10), n.w - (n.labelX ? n.labelX - n.x : 12) - 12, n.group ? 14 : 16, n.group ? null : n.id);
  }
  d.edges.forEach((e, i) => {
    const [x, y] = e.points[0];
    elements.push({
      id: `edge-${i}`, type: 'arrow', x, y, angle: 0,
      width: Math.max(...e.points.map(p => p[0])) - Math.min(...e.points.map(p => p[0])),
      height: Math.max(...e.points.map(p => p[1])) - Math.min(...e.points.map(p => p[1])),
      points: e.points.map(p => [p[0] - x, p[1] - y]), strokeColor: '#29b6f6',
      strokeWidth: 2, fillStyle: 'solid', roughness: 0, opacity: 100,
      startArrowhead: null, endArrowhead: 'arrow',
    });
    text(`edge-${i}-label`, e.text, e.x - 110, e.y - 20, 240, 14);
  });
  return JSON.stringify({ type: 'excalidraw', version: 2, source: 'showcase-diagram-generator', elements, appState: { viewBackgroundColor: '#1e1f26' }, files: {} }, null, 2) + '\n';
}
function makeMermaid(d) {
  const lines = ['%% ' + d.title, '%%{init: {"theme":"dark","themeVariables":{"fontFamily":"Segoe UI, Helvetica, Arial, sans-serif","primaryColor":"#14151a","primaryTextColor":"#e6e6e6","lineColor":"#29b6f6"}}}%%', 'flowchart TB'];
  const leaves = d.nodes.filter(n => !n.group);
  // Choose the innermost containing boundary; a Mermaid node belongs to one subgraph.
  for (const n of leaves) {
    const containers = d.nodes.filter(g => g.group && n.x >= g.x && n.y >= g.y && n.x + n.w <= g.x + g.w && n.y + n.h <= g.y + g.h);
    n.parent = containers.sort((a, b) => a.w * a.h - b.w * b.h)[0]?.id;
  }
  for (const g of d.nodes.filter(n => n.group)) {
    const members = leaves.filter(n => n.parent === g.id);
    if (!members.length) continue;
    lines.push(`  subgraph ${g.id}["${g.text}"]`);
    members.forEach(n => lines.push(`    ${n.id}["${xml(n.text).replaceAll('\n', '<br/>')}"]`));
    lines.push('  end');
  }
  leaves.filter(n => !n.parent).forEach(n => lines.push(`  ${n.id}["${xml(n.text).replaceAll('\n', '<br/>')}"]`));
  d.edges.forEach(e => lines.push(`  ${e.from} -->|"${e.text}"| ${e.to}`));
  return lines.join('\n') + '\n';
}

for (const d of diagrams) {
  for (const [extension, content] of [['svg', makeSvg(d)], ['excalidraw', makeExcalidraw(d)], ['mmd', makeMermaid(d)]]) {
    const path = resolve(root, `${d.name}.${extension}`);
    if (check) {
      if (readFileSync(path, 'utf8') !== content) throw new Error(`Diagram drift: ${path}`);
    } else {
      mkdirSync(dirname(path), { recursive: true });
      writeFileSync(path, content);
    }
  }
}
console.log(`PASS: ${diagrams.length} diagrams ${check ? 'match their sources' : 'generated'} (SVG, Mermaid, Excalidraw).`);
