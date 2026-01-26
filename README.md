# Private VNet Observability Sample

Demonstrate how Azure SRE Agent can investigate and debug resources in a private VNet when Log Analytics queries are **blocked by Private Link**—using a VNet-integrated MCP server as a query proxy.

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
│  │  │         analyze_errors (multi-source), check_vm_health        │     ││
│  │  │         + analyze_linux_errors, analyze_windows_errors,       │     ││
│  │  │           analyze_container_errors, analyze_azure_failures    │     ││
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

- Azure subscription with Contributor access
- Azure CLI installed
- Docker (for building MCP server image)

## Proving It Works

### Test 1: Query from Outside VNet (BLOCKED)

```bash
curl -X POST "https://log-analytics-mcp.happydune-ad37d82a.eastus2.azurecontainerapps.io/mcp/" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -H "X-API-Key: your-api-key" \
  -d '{"jsonrpc":"2.0","method":"tools/call","params":{"name":"list_tables"},"id":1}'
```

**Result: BLOCKED** ❌
```
InsufficientAccessError: The query was blocked due to private link configuration.
```

### Test 2: Query from Inside VNet (SUCCESS)

```bash
curl -X POST "https://log-analytics-mcp-vnet.redbay-525c1802.eastus.azurecontainerapps.io/mcp/" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -H "X-API-Key: your-api-key" \
  -d '{"jsonrpc":"2.0","method":"tools/call","params":{"name":"list_tables"},"id":1}'
```

**Result: SUCCESS** ✅
```json
{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"Found 15 tables..."}]}}
```

## Quick Start

### 1. Deploy the VNet-Integrated Environment

```powershell
# Create resource group
az group create --name vnet-test-rg --location eastus

# Create VNet
az network vnet create --resource-group vnet-test-rg --name vnet-test-vnet \
  --address-prefix 10.0.0.0/16 --subnet-name infrastructure --subnet-prefix 10.0.0.0/23

# Create VNet-integrated Container Apps environment
az containerapp env create --name vnet-test-env --resource-group vnet-test-rg \
  --location eastus --infrastructure-subnet-resource-id /subscriptions/.../infrastructure

# Create Log Analytics workspace
az monitor log-analytics workspace create --resource-group vnet-test-rg \
  --workspace-name workspace-vnettest --location eastus
```

### 2. Configure Private Link (Block Public Queries)

```powershell
# Create AMPLS and link workspace
az monitor private-link-scope create --name vnet-test-ampls --resource-group vnet-test-rg

# Set to Private Only
az monitor private-link-scope update --name vnet-test-ampls --resource-group vnet-test-rg \
  --query-access PrivateOnly

# Disable public query access
az monitor log-analytics workspace update --resource-group vnet-test-rg \
  --workspace-name workspace-vnettest --set properties.publicNetworkAccessForQuery=Disabled
```

### 3. Deploy the MCP Server

```powershell
# Create ACR (VNet environments can't pull from public registries)
az acr create --resource-group vnet-test-rg --name yourregistryname --sku Basic

# Build and push image
az acr build --registry yourregistryname --image log-analytics-mcp:latest .

# Deploy with Managed Identity
az containerapp create --name log-analytics-mcp-vnet --resource-group vnet-test-rg \
  --environment vnet-test-env --image yourregistryname.azurecr.io/log-analytics-mcp:latest \
  --target-port 8000 --ingress external --system-assigned

# Grant Log Analytics Reader role
az role assignment create --assignee-object-id $(az containerapp show ...) \
  --role "Log Analytics Reader" --scope /subscriptions/.../workspaces/workspace-vnettest
```

### 4. Configure SRE Agent

```yaml
name: PrivateVNetObservabilityAgent
mcp_tools:
  - LogAnalyticsMCP

tool_definitions:
  LogAnalyticsMCP:
    type: mcp
    transport: streamable_http
    url: https://log-analytics-mcp-vnet.*.azurecontainerapps.io/mcp/
    headers:
      X-API-Key: "${MCP_API_KEY}"
```

### 5. Debug with SRE Agent

> "Show me the tables available in my private Log Analytics workspace"

> "Query the last 10 errors from the application logs"

### 6. Cleanup

```powershell
az group delete --name vnet-test-rg --yes --no-wait
```

## What You'll Learn

- Deploying MCP servers in VNet-integrated Container Apps
- Configuring Private Link to block public queries
- Using Managed Identity for secure Azure authentication
- Streamable HTTP transport for remote MCP access

## Files in This Sample

| File | Description |
|------|-------------|
| `deploy-sample.ps1` | Full environment deployment |
| `inject-failure.ps1` | Simulate application issues |
| `fix-issue.ps1` | Apply the remediation |
| `cleanup.ps1` | Delete all resources |
| `blog-post.md` | Full tutorial article |

## Estimated Cost

| Resource | Hourly Cost | Notes |
|----------|-------------|-------|
| Container Apps (MCP Server) | ~$0.05 | Consumption plan |
| Log Analytics ingestion | ~$0.10 | Based on log volume |
| Container Registry (Basic) | ~$0.01 | Per hour |
| **Total** | ~$0.16/hour | For demo duration |

> 💡 **Tip**: Run cleanup immediately after the demo to minimize costs.

## Security Benefits

This architecture provides:

1. **Query blocking enforced** - `publicNetworkAccessForQuery: Disabled` actually blocks external queries
2. **MCP as trusted proxy** - Only the VNet MCP server can query logs
3. **Managed Identity** - No secrets stored, Azure handles authentication
4. **API key protection** - MCP endpoint requires authentication
5. **Audit trail** - All MCP queries logged in Container Apps

## Key Pattern: MCP as Query Proxy

This sample demonstrates a reusable pattern for any Private Link-protected resource:

1. Deploy an MCP server inside the VNet
2. Grant it access via Managed Identity
3. Expose it via Streamable HTTP
4. Configure SRE Agent to use it as a tool

Works for: Log Analytics, Application Insights, Azure SQL, Cosmos DB, and more.

## Next Steps

- Build MCP servers for other Private Link services
- Add custom tools for domain-specific queries
- Configure alerts for proactive incident detection
- Integrate with Azure Monitor Workbooks for dashboards
