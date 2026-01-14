---
title: "Debugging Private Networks When Public Queries Are Blocked: Azure SRE Agent + MCP"
description: "How Azure SRE Agent investigates resources in isolated VNets using a VNet-integrated MCP server—when Log Analytics queries are blocked by Private Link"
author: Azure SRE Agent Team
date: 2025-01-15
tags: [azure, sre-agent, private-link, vnet, mcp, security, observability, log-analytics, container-apps]
---

# Debugging Private Network Issues When Public Queries Are Blocked

**TL;DR:** When Azure Private Link blocks public queries to your Log Analytics workspace, Azure SRE Agent can still investigate issues—by delegating queries to an MCP server running inside your VNet. The MCP server queries Log Analytics from within the private network, and SRE Agent coordinates the investigation remotely.

## The Private Network Security Challenge

Modern cloud architecture often requires strict network isolation:

**Security teams say:** *"No public access to Log Analytics. Private Link with query access blocked from outside the VNet."*

**SRE teams say:** *"How is our AI agent supposed to query logs if it can't reach Log Analytics?"*

This creates a real problem. When you configure Azure Monitor Private Link Scope (AMPLS) with `queryAccessMode: PrivateOnly` and disable public query access on your Log Analytics workspace, **all external queries are blocked**—including those from Azure SRE Agent.

Try querying from outside the VNet and you'll see:

```
InsufficientAccessError: The query was blocked due to private link configuration. 
Access is denied because this request was not made through a private endpoint.
```

**The question:** How can an AI agent investigate issues in a workspace it can't query?

## The Solution: MCP Server Inside the VNet

The answer is the Model Context Protocol (MCP). Instead of SRE Agent querying Log Analytics directly, we deploy an **MCP server inside the VNet** that can query Log Analytics on the agent's behalf.

![Architecture diagram showing MCP server inside VNet querying Log Analytics](./images/01-architecture.png)

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                   Private VNet (VNet-Integrated Environment)                │
│                                                                             │
│  ┌─────────────────────────────────────────────────────────────────────────┐│
│  │                     Azure Container Apps Environment                    ││
│  │                         (VNet-Integrated)                               ││
│  │                                                                          ││
│  │  ┌─────────────────────────────────────────────────────────────────┐    ││
│  │  │              Log Analytics MCP Server                           │    ││
│  │  │     (log-analytics-mcp-vnet.*.azurecontainerapps.io)           │    ││
│  │  │                                                                  │    ││
│  │  │  Tools:                                                          │    ││
│  │  │  ├── query_logs        - Execute any KQL query                  │    ││
│  │  │  ├── list_tables       - Discover available tables              │    ││
│  │  │  ├── get_workspace_info - Data volume and usage stats          │    ││
│  │  │  ├── analyze_errors    - Pre-built error pattern analysis      │    ││
│  │  │  └── check_vm_health   - Heartbeat, CPU, memory, error count   │    ││
│  │  │                                                                  │    ││
│  │  │  Authentication: Managed Identity (Log Analytics Reader)        │    ││
│  │  └───────────────────────────┬─────────────────────────────────────┘    ││
│  │                              │                                          ││
│  └──────────────────────────────┼──────────────────────────────────────────┘│
│                                 │ Internal query via Private Endpoint       │
│                                 ▼                                           │
│  ┌─────────────────────────────────────────────────────────────────────────┐│
│  │                    Log Analytics Workspace                              ││
│  │                                                                          ││
│  │  Settings:                                                               ││
│  │  • publicNetworkAccessForQuery: Disabled                                ││
│  │  • AMPLS queryAccessMode: PrivateOnly                                   ││
│  │                                                                          ││
│  │  Tables: Syslog, Perf, Heartbeat, ContainerLog, etc.                   ││
│  └─────────────────────────────────────────────────────────────────────────┘│
└─────────────────────────────────────────────────────────────────────────────┘
                                 │
                                 │ Streamable HTTP (MCP Protocol)
                                 ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                         Azure SRE Agent                                     │
│                    (Outside the VNet)                                       │
│                                                                             │
│  "Investigate the errors in my private Log Analytics workspace"            │
│                                                                             │
│  ✓ Calls MCP server tools over Streamable HTTP                             │
│  ✓ MCP server queries Log Analytics internally                              │
│  ✓ Results returned to agent for analysis                                   │
│  ✓ No direct VNet access required                                           │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Key Insight

The MCP server acts as a **trusted bridge**:
- It runs **inside** the VNet, so it can query the Private Link-protected workspace
- It exposes an **HTTP endpoint** that SRE Agent can call from anywhere
- It uses **Managed Identity** for authentication—no secrets needed
- It **transforms natural language requests** into KQL queries

## The 3 AM Incident

Let's walk through a real scenario.

### The Alert

It's 3:17 AM. Your phone buzzes:

> **CRITICAL: Payment Service - High Error Rate**  
> Affected: app-vm (10.0.1.10)  
> Error rate: 47% (threshold: 5%)

![Alert notification](./images/02-alert.png)

In the old world, you'd be scrambling for VPN credentials. But you have Azure SRE Agent.

### The Investigation

You open SRE Agent from your phone (or laptop—no VPN needed) and type:

> "I got an alert about high error rates on app-vm in my private network. The VM has no public IP, but logs should be in Log Analytics. Can you investigate?"

Within seconds, SRE Agent responds:

![SRE Agent investigating the issue](./images/03-investigation.png)

```
I'll query Log Analytics for recent errors from app-vm. Let me check 
the Syslog and performance data...

Found 47 error entries in the last 15 minutes from app-vm. 
Here's what I'm seeing:

📊 Error Pattern Analysis:
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
• 23 × "Connection to database timed out after 30000ms"
• 12 × "Failed to process transaction: Connection refused"  
• 8 × "Circuit breaker OPEN for database connection pool"
• 4 × "OutOfMemoryError in transaction handler thread"

🔍 Root Cause Indicators:
The errors suggest a cascade failure:
1. Database connectivity issues started first
2. Connection pool exhausted, circuit breaker opened
3. Memory pressure built up from queued requests
4. Application became unresponsive

Let me check the performance metrics and correlate with db-vm...
```

### Cross-VM Correlation

Without any additional prompting, SRE Agent digs deeper:

![Cross-VM correlation analysis](./images/04-correlation.png)

```
📈 Performance Analysis (Last 30 minutes):

app-vm:
├── Memory: 94% used (up from 45% baseline) ⚠️
├── CPU: 78% (elevated)
└── First error: 03:02 AM

db-vm:
├── Disk I/O: 450 MB/s writes (unusual spike) ⚠️
├── MySQL errors: "Too many connections", "Lock wait timeout"
└── First error: 02:58 AM

web-vm:
├── nginx: "upstream timed out", "502 Bad Gateway"
└── First error: 03:05 AM

🔗 Correlation Timeline:
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
02:58 - db-vm: High disk I/O, MySQL connection issues begin
03:02 - app-vm: Database timeouts start, memory climbing
03:05 - web-vm: Upstream timeouts, 502 errors to users
03:17 - Alert triggered (47% error rate)

💡 Root Cause:
The issue originated on db-vm with abnormal disk I/O causing 
MySQL connection failures. This cascaded to app-vm (connection 
timeouts, memory pressure) and finally to web-vm (502 errors).

Recommendation: Investigate what caused the disk I/O spike on 
db-vm. Check for runaway queries, backup jobs, or disk issues.
```

### The Resolution

Based on SRE Agent's analysis, you know exactly where to focus. The issue isn't the app-vm memory (a symptom)—it's the db-vm disk I/O (the root cause).

You can even ask SRE Agent for specific KQL queries to run:

> "Give me a KQL query to find the exact MySQL statements that caused the lock wait timeouts"

```kusto
Syslog
| where TimeGenerated > ago(1h)
| where Computer == "db-vm"
| where SyslogMessage contains "Lock wait" or SyslogMessage contains "Deadlock"
| project TimeGenerated, SyslogMessage
| order by TimeGenerated desc
```

![SRE Agent providing KQL query](./images/05-resolution.png)

**Time from alert to root cause identification: Under 5 minutes.**

No VPN. No Bastion. No SSH. Just answers.

## Why This Matters

### Security Benefits

| Concern | How This Architecture Addresses It |
|---------|-----------------------------------|
| **Data in transit** | Private Link keeps all data on Azure backbone |
| **Public exposure** | VMs have zero public IPs |
| **Access control** | RBAC on Log Analytics, no direct VM access needed |
| **Audit trail** | All SRE Agent queries logged in Azure Activity Log |
| **Compliance** | Data never leaves your Azure region |

### Operational Benefits

| Old Way | New Way |
|---------|---------|
| VPN + Bastion + SSH | Open browser, ask a question |
| grep across 10 VMs | Single query, all VMs at once |
| Requires network expertise | Natural language queries |
| 30+ minutes to understand | Under 5 minutes to root cause |

## Proving It Works: Blocked vs. Allowed

Let's prove that Public Link actually blocks queries and that the VNet MCP server can bypass this block.

### Test 1: Query from Outside the VNet (BLOCKED)

First, try querying Log Analytics from a server **outside** the VNet. This simulates what happens when SRE Agent tries to query directly:

```bash
# MCP server running OUTSIDE the VNet
curl -X POST "https://log-analytics-mcp.happydune-ad37d82a.eastus2.azurecontainerapps.io/mcp/" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -H "X-API-Key: your-api-key" \
  -d '{
    "jsonrpc": "2.0",
    "method": "tools/call",
    "params": {
      "name": "list_tables",
      "arguments": {}
    },
    "id": 1
  }'
```

**Result: BLOCKED** ❌

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "error": {
    "code": -32603,
    "message": "InsufficientAccessError: The query was blocked due to private link 
    configuration. Access is denied because this request was not made through 
    a private endpoint..."
  }
}
```

### Test 2: Query from Inside the VNet (SUCCESS)

Now try the same query using the MCP server running **inside** the VNet:

```bash
# MCP server running INSIDE the VNet
curl -X POST "https://log-analytics-mcp-vnet.redbay-525c1802.eastus.azurecontainerapps.io/mcp/" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -H "X-API-Key: your-api-key" \
  -d '{
    "jsonrpc": "2.0",
    "method": "tools/call",
    "params": {
      "name": "list_tables",
      "arguments": {}
    },
    "id": 1
  }'
```

**Result: SUCCESS** ✅

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "result": {
    "content": [
      {
        "type": "text",
        "text": "Found 15 tables in the workspace:\n\n1. AzureDiagnostics\n2. ContainerAppConsoleLogs\n3. ContainerAppSystemLogs\n..."
      }
    ]
  }
}
```

**This proves the architecture works:** The VNet MCP server can access the Private Link-protected workspace while external access is blocked.

## Try It Yourself

Want to experience this pattern firsthand? Here's how to deploy the full demo.

### Prerequisites

- Azure subscription with Contributor access
- Azure CLI installed
- Docker (for building the MCP server image)

### Step 1: Deploy the VNet-Integrated Environment

```powershell
# Create resource group
az group create --name vnet-test-rg --location eastus

# Create VNet
az network vnet create \
  --resource-group vnet-test-rg \
  --name vnet-test-vnet \
  --address-prefix 10.0.0.0/16 \
  --subnet-name infrastructure \
  --subnet-prefix 10.0.0.0/23

# Create VNet-integrated Container Apps environment
az containerapp env create \
  --name vnet-test-env \
  --resource-group vnet-test-rg \
  --location eastus \
  --infrastructure-subnet-resource-id "/subscriptions/{sub}/resourceGroups/vnet-test-rg/providers/Microsoft.Network/virtualNetworks/vnet-test-vnet/subnets/infrastructure" \
  --internal-only false

# Create Log Analytics workspace
az monitor log-analytics workspace create \
  --resource-group vnet-test-rg \
  --workspace-name workspace-vnettest \
  --location eastus
```

### Step 2: Configure Private Link (Block Public Access)

```powershell
# Create Azure Monitor Private Link Scope
az monitor private-link-scope create \
  --name vnet-test-ampls \
  --resource-group vnet-test-rg

# Link workspace to AMPLS
az monitor private-link-scope scoped-resource create \
  --name log-analytics-link \
  --resource-group vnet-test-rg \
  --scope-name vnet-test-ampls \
  --linked-resource "/subscriptions/{sub}/resourceGroups/vnet-test-rg/providers/Microsoft.OperationalInsights/workspaces/workspace-vnettest"

# Set AMPLS to Private Only (block public queries)
az monitor private-link-scope update \
  --name vnet-test-ampls \
  --resource-group vnet-test-rg \
  --query-access PrivateOnly

# Disable public query access on workspace
az monitor log-analytics workspace update \
  --resource-group vnet-test-rg \
  --workspace-name workspace-vnettest \
  --set properties.publicNetworkAccessForQuery=Disabled
```

### Step 3: Deploy the MCP Server

```powershell
# Create Azure Container Registry (VNet environments can't pull from public registries)
az acr create \
  --resource-group vnet-test-rg \
  --name yourregistryname \
  --sku Basic

# Build and push the MCP server image
az acr build \
  --registry yourregistryname \
  --image log-analytics-mcp:latest \
  --file Dockerfile .

# Deploy Container App with Managed Identity
az containerapp create \
  --name log-analytics-mcp-vnet \
  --resource-group vnet-test-rg \
  --environment vnet-test-env \
  --image yourregistryname.azurecr.io/log-analytics-mcp:latest \
  --target-port 8000 \
  --ingress external \
  --env-vars "LOG_ANALYTICS_WORKSPACE_ID=your-workspace-guid" "MCP_API_KEY=your-api-key" \
  --system-assigned \
  --registry-server yourregistryname.azurecr.io

# Grant Log Analytics Reader role to the Container App
az role assignment create \
  --assignee-object-id $(az containerapp show --name log-analytics-mcp-vnet --resource-group vnet-test-rg --query identity.principalId -o tsv) \
  --role "Log Analytics Reader" \
  --scope "/subscriptions/{sub}/resourceGroups/vnet-test-rg/providers/Microsoft.OperationalInsights/workspaces/workspace-vnettest"
```

### Step 4: Configure SRE Agent

Add the MCP server to your SRE Agent subagent configuration:

```yaml
name: PrivateVNetObservabilityAgent
description: Investigate issues in private VNet resources via MCP
system_prompt: |
  You investigate issues in private VNet environments where Log Analytics 
  queries are blocked by Private Link. Use the MCP tools to query logs.

mcp_tools:
  - LogAnalyticsMCP

tool_definitions:
  LogAnalyticsMCP:
    type: mcp
    description: Query Log Analytics in private VNet
    transport: streamable_http
    url: https://log-analytics-mcp-vnet.redbay-525c1802.eastus.azurecontainerapps.io/mcp/
    headers:
      X-API-Key: "${MCP_API_KEY}"
```

## Configuring the Subagent in SRE Agent Portal

To use this MCP server with Azure SRE Agent, you need to configure both an **MCP Connection** and a **Subagent**. Here's the complete setup.

### Configure the MCP Connection

In the Azure SRE Agent portal, navigate to **Settings → MCP Connections** and add:

| Field | Value |
|-------|-------|
| Name | `LogAnalyticsMCP` |
| URL | `https://log-analytics-mcp-vnet.{your-env}.{region}.azurecontainerapps.io/mcp/` |
| Transport | HTTP (Streamable) |
| Authentication | API Key |
| Header Name | `X-API-Key` |
| Header Value | Your MCP server API key |

### Create the Subagent in Subagent Builder

In the **Subagent Builder**, create a new subagent with the following configuration:

**Subagent Name:**
```
PrivateVNetObservabilityAgent
```

**Description (Handoff Description):**

This is critical for proper routing. The description tells the meta-agent when to hand off to this subagent:

```
Hand off to this agent when the user needs to:
- Debug resources in private VNets that can't be accessed directly
- Investigate network connectivity issues in isolated environments
- Query logs from VMs or Container Apps behind Private Link
- Analyze errors from resources without public network access
This agent uses Log Analytics MCP to access logs via Private Link.
```

**System Prompt:**

```
You are a specialized Site Reliability Engineer focused on debugging issues with 
resources deployed in private Azure Virtual Networks.

## Your Expertise
- Troubleshooting connectivity issues in private VNets
- Analyzing logs from resources that aren't directly accessible via public internet
- Identifying network configuration problems
- Diagnosing DNS resolution failures in private networks
- Debugging Azure Container Apps deployed in private VNet environments

## Available MCP Tools
You have access to the Log Analytics MCP server which queries logs from resources
connected to Log Analytics workspaces via Private Link:

1. **query_logs** - Execute KQL queries against the Log Analytics workspace
   - Parameters: 
     - query (string, required): The KQL query to execute
     - timespan (string, optional): Time range like "PT1H", "P1D", "P7D"
   - Example: query_logs(query="ContainerAppConsoleLogs_CL | take 10", timespan="PT24H")

2. **list_tables** - Discover available log tables in the workspace
   - No parameters required
   - Returns table names and their schema

3. **get_workspace_info** - Get workspace configuration details
   - No parameters required
   - Returns workspace ID, location, retention settings

4. **analyze_errors** - Quick error trend analysis
   - Parameters: hours (integer, optional, default: 24)
   - Returns error counts and patterns

5. **check_vm_health** - Check VM heartbeat and connectivity status
   - No parameters required
   - Returns VM health status from Heartbeat table

## Troubleshooting Workflow
1. First understand the problem scope (which resources, what symptoms)
2. Use **list_tables** to discover available log sources
3. Check resource health:
   - For VMs: use **check_vm_health** or query Heartbeat table
   - For Container Apps: query ContainerAppSystemLogs_CL
4. Search for errors using **query_logs** with KQL
5. Use **analyze_errors** for quick error pattern detection
6. Correlate errors with recent deployments or changes
7. Provide actionable remediation steps

## Common Log Tables
| Table | Description |
|-------|-------------|
| Heartbeat | VM connectivity status |
| ContainerAppSystemLogs_CL | Container App system events (start, stop, scale) |
| ContainerAppConsoleLogs_CL | Container App console output (stdout/stderr) |
| AppExceptions | Application exceptions |
| AppTraces | Application traces |
| AzureDiagnostics | Azure resource diagnostics |

## Best Practices
- Always start with a time-bounded query (use timespan parameter)
- Use summarize and project to keep results manageable
- Correlate errors across multiple tables when investigating
- Provide specific, actionable recommendations
- When no data is found, suggest checking if the resource is sending logs
```

**MCP Tools:**
Select the MCP connection you created:
```
LogAnalyticsMCP
```

**Handoffs:**
Enable handoff back to the main agent:
```
meta_agent
```

**Settings:**

| Setting | Value |
|---------|-------|
| Temperature | 0.3 |
| Allow Parallel Tool Calls | Enabled |
| Max Reflection Count | 2 |

### Complete YAML Configuration

For reference, here's the complete YAML that you can import into the Subagent Builder:

```yaml
name: PrivateVNetObservabilityAgent

system_prompt: |
  You are a specialized Site Reliability Engineer focused on debugging issues with 
  resources deployed in private Azure Virtual Networks.
  
  ## Your Expertise
  - Troubleshooting connectivity issues in private VNets
  - Analyzing logs from resources that aren't directly accessible via public internet
  - Identifying network configuration problems
  - Diagnosing DNS resolution failures in private networks
  - Debugging Azure Container Apps deployed in private VNet environments
  
  ## Available MCP Tools
  You have access to the Log Analytics MCP server which queries logs from resources
  connected to Log Analytics workspaces via Private Link:
  
  1. **query_logs** - Execute KQL queries against the Log Analytics workspace
     - Parameters: 
       - query (string, required): The KQL query to execute
       - timespan (string, optional): Time range like "PT1H", "P1D", "P7D"
  
  2. **list_tables** - Discover available log tables in the workspace
  
  3. **get_workspace_info** - Get workspace configuration details
  
  4. **analyze_errors** - Quick error trend analysis
     - Parameters: hours (integer, optional, default: 24)
  
  5. **check_vm_health** - Check VM heartbeat and connectivity status
  
  ## Troubleshooting Workflow
  1. First understand the problem scope (which resources, what symptoms)
  2. Use **list_tables** to discover available log sources
  3. Check resource health via appropriate tables
  4. Search for errors using **query_logs** with KQL
  5. Use **analyze_errors** for quick error pattern detection
  6. Correlate errors with recent deployments or changes
  7. Provide actionable remediation steps

handoff_description: |
  Hand off to this agent when the user needs to:
  - Debug resources in private VNets that can't be accessed directly
  - Investigate network connectivity issues in isolated environments
  - Query logs from VMs or Container Apps behind Private Link
  - Analyze errors from resources without public network access
  This agent uses Log Analytics MCP to access logs via Private Link.

mcp_tools:
  - LogAnalyticsMCP

handoffs:
  - meta_agent

temperature: 0.3
allow_parallel_tool_calls: true
max_reflection_count: 2
```

### Step 5: Test the Integration

Ask SRE Agent to investigate:

> "Show me the tables available in my private Log Analytics workspace"

> "Query the last 10 container logs from my application"

> "Check if there are any errors in the system logs"

## The Architecture in Detail

### Why This Works

The key is that **data ingestion** and **query access** use different network paths:

| Path | Direction | Network |
|------|-----------|---------|
| Azure Monitor Agent → Log Analytics | Ingest | Can use Private Endpoint OR public |
| External Query → Log Analytics | Query | **BLOCKED** by Private Link |
| VNet MCP → Log Analytics | Query | **ALLOWED** via Private Endpoint |
| SRE Agent → MCP Server | Query | Public HTTPS (MCP protocol) |

The MCP server acts as a **query proxy** that runs inside the trusted network boundary.

### MCP Server Configuration

The Log Analytics MCP Server is open-source and uses:

- **Python 3.10+** with `mcp[cli]` framework
- **azure-monitor-query** SDK for Log Analytics
- **Streamable HTTP transport** for remote access
- **Managed Identity** for Azure authentication

**GitHub Repository:** [github.com/BandaruDheeraj/log-analytics-mcp-server](https://github.com/BandaruDheeraj/log-analytics-mcp-server)

### Available MCP Tools

| Tool | Description |
|------|-------------|
| `query_logs` | Execute any KQL query against the workspace |
| `list_tables` | Discover available tables and their schemas |
| `get_workspace_info` | Get workspace metadata and data volume stats |
| `analyze_errors` | Pre-built error pattern analysis |
| `check_vm_health` | Heartbeat, CPU, memory, error count summary |

### Security Considerations

When deploying an MCP server as a query proxy, consider:

| Concern | Mitigation |
|---------|------------|
| **API Authentication** | Use API key in header (`X-API-Key`) |
| **Managed Identity** | Container App uses system-assigned MI for Azure auth |
| **Network Isolation** | MCP server runs in VNet-integrated environment |
| **Query Auditing** | All queries logged in Container Apps system logs |
| **RBAC** | Grant only `Log Analytics Reader` role to MI |

## Beyond Log Analytics

This MCP proxy pattern extends to any Azure service with Private Link:

| Service | Private Link | MCP Server Potential |
|---------|-------------|---------------------|
| Log Analytics | ✅ | ✅ Query logs via KQL |
| Application Insights | ✅ | ✅ Query app telemetry |
| Azure Data Explorer | ✅ | ✅ Query Kusto clusters |
| Azure SQL | ✅ | ✅ Query databases |
| Cosmos DB | ✅ | ✅ Query collections |
| Storage Accounts | ✅ | ✅ Access blob/table data |

**The pattern:** Deploy an MCP server inside the private network, grant it access to the resource, and expose it to SRE Agent via Streamable HTTP.

## Key Takeaways

### 🔐 Private Link Blocks Queries
When you set `publicNetworkAccessForQuery: Disabled` and `queryAccessMode: PrivateOnly`, Log Analytics queries from outside the VNet are **actually blocked**. This is real security, not just data-in-transit encryption.

### 🌉 MCP Servers as Bridges
MCP servers running inside your VNet can act as trusted query proxies. They authenticate with Managed Identity, query the protected resource, and return results over public HTTPS.

### 🚀 Streamable HTTP for Remote Access
The Streamable HTTP transport (`/mcp/` endpoint) enables MCP servers to be called from anywhere, not just local STDIO. This is essential for cloud-hosted MCP servers.

### ⚡ Zero VPN, Zero Bastion
You don't need VPN access to debug issues in private networks. SRE Agent coordinates with the MCP server, which does the actual querying from inside the trusted boundary.

### 🔄 Reusable Pattern
This isn't just for Log Analytics. Any Private Link-protected resource can be made accessible to AI agents through a VNet-deployed MCP server.

## Get Started

Ready to bring this pattern to your environment?

1. **Deploy a VNet-integrated Container Apps environment**
2. **Set up Azure Monitor Private Link Scope** with `queryAccessMode: PrivateOnly`
3. **Disable public query access** on your Log Analytics workspace
4. **Deploy the Log Analytics MCP server** with Managed Identity
5. **Configure SRE Agent** to use the MCP server via Streamable HTTP
6. **Start investigating** without ever needing VPN access

### Resources

- [Log Analytics MCP Server (GitHub)](https://github.com/BandaruDheeraj/log-analytics-mcp-server) - Open source MCP server
- [Azure Monitor Private Link documentation](https://docs.microsoft.com/azure/azure-monitor/logs/private-link-security)
- [Container Apps VNet integration](https://docs.microsoft.com/azure/container-apps/vnet-custom)
- [MCP Streamable HTTP transport](https://modelcontextprotocol.io/specification/2024-11-05/basic/transports)
- [Sample environment](./README.md)

---

*This blog post is based on a real working demo. The MCP servers referenced (`log-analytics-mcp-vnet` and `log-analytics-mcp`) are live and demonstrate the blocked vs. allowed query behavior.*

*Questions or feedback? Join the discussion on the [Azure SRE Agent community](https://github.com/Azure/sre-agent/discussions).*
