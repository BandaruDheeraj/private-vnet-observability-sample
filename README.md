# Private VNet Observability Sample

Demonstrate how Azure SRE Agent can investigate and debug resources in a private VNet when Log Analytics queries are **blocked by Private Link**—using a VNet-integrated MCP server as a query proxy.

## 🚀 Quick Start: Deploy with One Command

```bash
azd up
```

That's it! This single command will:
- Create a complete private VNet environment
- Deploy 3 VMs with no public IPs (web, app, db)
- Configure Azure Monitor Private Link Scope (queries blocked publicly)
- Deploy the Log Analytics MCP server inside the VNet
- Set up Azure Monitor Agent on all VMs
- Output the MCP endpoint and API key for SRE Agent configuration

## Scenario Overview

**Problem**: You've configured Azure Monitor Private Link Scope (AMPLS) with `queryAccessMode: PrivateOnly` and disabled public query access on your Log Analytics workspace. Now **all external queries are blocked**—including those from Azure SRE Agent.

**SRE Agent Value**: By deploying an MCP server inside the VNet, SRE Agent can still query logs. The MCP server runs inside the trusted network boundary and queries Log Analytics on behalf of the agent.

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                   Private VNet (VNet-Integrated Environment)                │
│                                                                             │
│  ┌─────────────────────────────────────────────────────────────────────────┐│
│  │                  Azure Container Apps Environment                       ││
│  │                       (VNet-Integrated)                                 ││
│  │                                                                          ││
│  │  ┌────────────────────────────────────────────────────────────────┐     ││
│  │  │           Log Analytics MCP Server                             │     ││
│  │  │   log-analytics-mcp-vnet.*.azurecontainerapps.io              │     ││
│  │  │                                                                 │     ││
│  │  │  Tools: query_logs, list_tables, get_workspace_info,          │     ││
│  │  │         analyze_errors, check_vm_health                        │     ││
│  │  │                                                                 │     ││
│  │  │  Auth: Managed Identity (Log Analytics Reader)                 │     ││
│  │  └──────────────────────────┬─────────────────────────────────────┘     ││
│  │                             │                                            ││
│  └─────────────────────────────┼────────────────────────────────────────────┘│
│                                │ Query via Private Endpoint                  │
│                                ▼                                             │
│  ┌─────────────────────────────────────────────────────────────────────────┐│
│  │                    Log Analytics Workspace                              ││
│  │                                                                          ││
│  │  publicNetworkAccessForQuery: Disabled                                  ││
│  │  AMPLS queryAccessMode: PrivateOnly                                     ││
│  └─────────────────────────────────────────────────────────────────────────┘│
└─────────────────────────────────────────────────────────────────────────────┘
                                 │
                                 │ Streamable HTTP (MCP Protocol)
                                 ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                         Azure SRE Agent                                     │
│                    (Outside the VNet)                                       │
│                                                                             │
│  ✓ Calls MCP server tools over HTTPS                                       │
│  ✓ MCP server queries Log Analytics from inside VNet                       │
│  ✓ Results returned to agent for analysis                                  │
│  ✓ No direct VNet access required                                          │
└─────────────────────────────────────────────────────────────────────────────┘
```

## The Key Insight

**Data ingestion** and **query access** use different network paths:

| Path | Direction | Access |
|------|-----------|--------|
| Azure Monitor Agent → Log Analytics | Ingest | Can use Private Endpoint OR public |
| External Query → Log Analytics | Query | **BLOCKED** by Private Link |
| VNet MCP → Log Analytics | Query | **ALLOWED** via Private Endpoint |
| SRE Agent → MCP Server | Query | Public HTTPS (MCP protocol) |

## Prerequisites

- [Azure Developer CLI (azd)](https://learn.microsoft.com/azure/developer/azure-developer-cli/install-azd)
- Azure subscription with Contributor access
- [Azure CLI](https://docs.microsoft.com/cli/azure/install-azure-cli)
- [Docker](https://docs.docker.com/get-docker/) (for building MCP server image)

## What Gets Deployed

| Resource | Purpose |
|----------|---------|
| Resource Group | Container for all resources |
| Virtual Network | Private network with 3 subnets |
| 3 VMs (web, app, db) | Workload VMs with no public IPs |
| Log Analytics Workspace | Central log storage (query access disabled publicly) |
| Azure Monitor Private Link Scope | Enforces private-only queries |
| Private Endpoint | Enables private access to Log Analytics |
| Private DNS Zones | Resolves Azure Monitor endpoints privately |
| Container Apps Environment | VNet-integrated hosting for MCP server |
| Log Analytics MCP Server | Queries Log Analytics from inside VNet |
| Data Collection Rule | Configures log collection from VMs |
| Azure Monitor Agent | Collects logs/metrics from VMs |

## Deployment

### Option 1: One-Command Deployment (Recommended)

```bash
# Clone the repository
git clone https://github.com/Azure/sre-agent-samples
cd sre-agent-samples/private-vnet-observability

# Deploy everything with one command
azd up
```

You'll be prompted for:
- **Environment name**: A unique name for this deployment (e.g., `my-private-vnet-demo`)
- **Azure location**: The Azure region to deploy to (e.g., `eastus`)

After deployment (~15-20 minutes), you'll see:
```
╔═══════════════════════════════════════════════════════════════════════════╗
║  🎉 Deployment Complete!                                                  ║
╠═══════════════════════════════════════════════════════════════════════════╣
║                                                                           ║
║  MCP Server URL: https://ca-mcp-xxxxx.azurecontainerapps.io              ║
║  MCP Endpoint:   https://ca-mcp-xxxxx.azurecontainerapps.io/mcp/         ║
║  API Key:        mcp-xxxxxxxxxxxxxxxx                                    ║
║                                                                           ║
║  Configure Azure SRE Agent with these values!                            ║
║                                                                           ║
╚═══════════════════════════════════════════════════════════════════════════╝
```

### Option 2: Step-by-Step Deployment

If you prefer more control:

```bash
# Initialize the environment
azd init

# Provision Azure resources (VNet, VMs, Private Link, etc.)
azd provision

# Build and deploy the MCP server
azd deploy
```

## Proving It Works

### Test 1: Query from Outside VNet (BLOCKED)

```bash
# Get the workspace ID
WORKSPACE_ID=$(azd env get-value LOG_ANALYTICS_WORKSPACE_ID)

# Try to query from your local machine (outside VNet)
az monitor log-analytics query \
  --workspace "$WORKSPACE_ID" \
  --analytics-query "Heartbeat | take 5"
```

**Result: BLOCKED** ❌
```
InsufficientAccessError: The query was blocked due to private link configuration.
Access is denied because this request was not made through a private endpoint.
```

### Test 2: Query via MCP Server (SUCCESS)

```bash
# Get the MCP endpoint and API key
MCP_ENDPOINT=$(azd env get-value MCP_SERVER_ENDPOINT)
MCP_API_KEY=$(azd env get-value MCP_API_KEY)

# Query through the MCP server (which is inside the VNet)
curl -X POST "$MCP_ENDPOINT" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -H "X-API-Key: $MCP_API_KEY" \
  -d '{"jsonrpc":"2.0","method":"tools/call","params":{"name":"check_vm_health"},"id":1}'
```

**Result: SUCCESS** ✅
```json
{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"VM Health Status: 3 VMs reporting healthy..."}]}}
```

## Configure SRE Agent

After deployment, configure the MCP connection in SRE Agent Portal:

### 1. Add MCP Connection

Go to **Settings → MCP Connections** and add:

| Field | Value |
|-------|-------|
| **Name** | `LogAnalyticsMCP` |
| **URL** | `https://ca-mcp-xxxxx.azurecontainerapps.io/mcp/` |
| **Transport** | HTTP (Streamable) |
| **Auth Header** | `X-API-Key` |
| **Header Value** | Your API key from deployment output |

### 2. Create Subagent

Create a subagent with this system prompt:

```
You are a specialized Site Reliability Engineer focused on debugging issues 
with resources deployed in private Azure Virtual Networks.

You have access to Log Analytics MCP tools:
- query_logs: Execute KQL queries
- list_tables: Discover available log tables
- analyze_errors: Find error patterns across VMs
- check_vm_health: Check VM heartbeat and status

Use these tools to investigate issues in the private network.
```

### 3. Test the Integration

Ask SRE Agent:

> "Check the health of VMs in my private network"

> "Show me any errors from the last hour"

> "What tables are available in my Log Analytics workspace?"

## Injecting Test Failures

To simulate issues for SRE Agent to investigate, SSH into the VMs (via Azure Bastion or serial console):

```bash
# On web-vm - Generate authentication errors
logger -t webapp "ERROR: Authentication failed for user 'admin'"
logger -t webapp "ERROR: Login attempt rejected - invalid credentials"

# On app-vm - Create disk space warnings  
logger -t appservice "WARNING: Disk usage at 95%"
logger -t appservice "CRITICAL: Unable to write to /var/log"

# On db-vm - Simulate connection timeouts
logger -t database "ERROR: Connection timeout after 30s"
logger -t database "ERROR: Failed to connect to primary replica"
```

Then ask SRE Agent:

> "I'm getting alerts about errors on my VMs. Can you investigate?"

## Cleanup

Remove all deployed resources:

```bash
azd down
```

## What You'll Learn

- Deploying complete Azure infrastructure with `azd up`
- Configuring Private Link to block public queries
- Using Managed Identity for secure Azure authentication
- Streamable HTTP transport for remote MCP access
- MCP server as query proxy for private networks

## Files in This Sample

```
private-vnet-observability/
├── azure.yaml                    # azd manifest
├── README.md                     # This file
├── blog-post.md                  # Full tutorial article
├── infra/
│   ├── main.bicep               # Main infrastructure template
│   ├── abbreviations.json       # Resource naming abbreviations
│   └── modules/
│       ├── log-analytics.bicep  # Log Analytics + DCR
│       ├── vnet.bicep           # Virtual network + subnets
│       ├── private-link.bicep   # AMPLS + Private Endpoint + DNS
│       ├── virtual-machines.bicep # VMs + AMA extension
│       ├── container-apps-env.bicep # VNet-integrated CAE
│       └── mcp-server.bicep     # MCP server Container App
├── src/
│   └── log-analytics-mcp/
│       ├── server.py            # MCP server implementation
│       ├── Dockerfile           # Container image
│       └── requirements.txt     # Python dependencies
└── scripts/
    ├── post-provision.ps1       # Wait for VMs to be ready
    ├── post-provision.sh
    ├── post-deploy.ps1          # Show configuration instructions
    └── post-deploy.sh
```

## Estimated Cost

| Resource | Hourly Cost | Notes |
|----------|-------------|-------|
| 3 VMs (Standard_B2s) | ~$0.12 | Per VM |
| Container Apps (MCP Server) | ~$0.05 | Consumption plan |
| Log Analytics ingestion | ~$0.10 | Based on log volume |
| Container Registry (Basic) | ~$0.01 | Per hour |
| **Total** | ~$0.50/hour | For demo duration |

> 💡 **Tip**: Run `azd down` immediately after the demo to minimize costs.

## Security Benefits

This architecture provides:

| Benefit | How It Works |
|---------|--------------|
| **Query blocking enforced** | `publicNetworkAccessForQuery: Disabled` blocks external queries |
| **MCP as trusted proxy** | Only the VNet MCP server can query logs |
| **Managed Identity** | No secrets stored—Azure handles authentication |
| **API key protection** | MCP endpoint requires authentication |
| **Audit trail** | All MCP queries logged in Container Apps |

## Key Pattern: MCP as Query Proxy

This sample demonstrates a reusable pattern for any Private Link-protected resource:

1. ✅ Deploy an MCP server inside the VNet
2. ✅ Grant it access via Managed Identity
3. ✅ Expose it via Streamable HTTP
4. ✅ Configure SRE Agent to use it as a tool

Works for: **Log Analytics**, **Application Insights**, **Azure SQL**, **Cosmos DB**, and more.

## Next Steps

- [ ] Build MCP servers for other Private Link services
- [ ] Add custom tools for domain-specific queries
- [ ] Configure alerts for proactive incident detection
- [ ] Integrate with Azure Monitor Workbooks for dashboards

## Related Resources

- [Azure SRE Agent Documentation](https://learn.microsoft.com/azure/sre-agent)
- [Azure Developer CLI (azd)](https://learn.microsoft.com/azure/developer/azure-developer-cli/)
- [Azure Monitor Private Link](https://docs.microsoft.com/azure/azure-monitor/logs/private-link-security)
- [Container Apps VNet Integration](https://docs.microsoft.com/azure/container-apps/vnet-custom)
- [MCP Streamable HTTP Transport](https://modelcontextprotocol.io/specification/2024-11-05/basic/transports)
- [Blog Post: Debugging Private Networks](./blog-post.md)
