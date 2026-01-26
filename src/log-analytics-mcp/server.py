"""
Log Analytics MCP Server

A Model Context Protocol server that enables querying Azure Log Analytics
workspaces using KQL. This bridges Azure SRE Agent with Log Analytics data
from resources in private VNets.

Architecture:
- Runs inside a VNet-integrated Container App
- Queries Log Analytics via Private Endpoint (allowed)
- Exposes HTTPS endpoint for SRE Agent to call (via Streamable HTTP)
- Uses Managed Identity for authentication to Log Analytics
"""

import json
import logging
import os
import secrets
from datetime import timedelta

from azure.identity import DefaultAzureCredential
from azure.monitor.query import LogsQueryClient, LogsQueryStatus
from azure.core.exceptions import HttpResponseError
from dotenv import load_dotenv
from mcp.server.fastmcp import FastMCP
from mcp.server.transport_security import TransportSecuritySettings
from starlette.middleware.base import BaseHTTPMiddleware
from starlette.responses import JSONResponse

# Load environment variables
load_dotenv()

# Configure logging
logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("log-analytics-mcp")

# API Key for authentication (optional - if not set, auth is disabled)
API_KEY = os.getenv("MCP_API_KEY")
API_KEY_HEADER = os.getenv("MCP_API_KEY_HEADER", "X-API-Key")

if API_KEY:
    logger.info(f"API key authentication enabled (header: {API_KEY_HEADER})")
else:
    logger.warning("No MCP_API_KEY set - authentication is disabled!")

# Initialize Azure credential (uses Managed Identity in Container Apps)
credential = DefaultAzureCredential()
logs_client = LogsQueryClient(credential)

# Disable DNS rebinding protection for cloud deployments
transport_security = TransportSecuritySettings(
    enable_dns_rebinding_protection=False
)

# Create MCP server using FastMCP with stateless HTTP
mcp = FastMCP(
    "log-analytics-mcp-server",
    stateless_http=True,
    json_response=True,
    transport_security=transport_security
)


def get_workspace_id(workspace_id: str | None = None) -> str | None:
    """Get workspace ID from argument or environment."""
    return workspace_id or os.getenv("LOG_ANALYTICS_WORKSPACE_ID")


def parse_timespan(timespan: str | None) -> timedelta:
    """Parse ISO 8601 duration to timedelta."""
    if not timespan:
        return timedelta(hours=24)
    
    timespan = timespan.upper()
    if timespan.startswith("PT"):
        hours = 0
        minutes = 0
        remaining = timespan[2:]
        if "H" in remaining:
            h_idx = remaining.index("H")
            hours = int(remaining[:h_idx])
            remaining = remaining[h_idx + 1:]
        if "M" in remaining:
            m_idx = remaining.index("M")
            minutes = int(remaining[:m_idx])
        return timedelta(hours=hours, minutes=minutes)
    elif timespan.startswith("P"):
        remaining = timespan[1:]
        if "D" in remaining:
            d_idx = remaining.index("D")
            days = int(remaining[:d_idx])
            return timedelta(days=days)
    
    return timedelta(hours=24)


def format_query_results(response) -> str:
    """Format Log Analytics query results as readable text."""
    if response.status == LogsQueryStatus.SUCCESS:
        tables = response.tables
        if not tables:
            return "Query returned no results."
        
        results = []
        for table in tables:
            columns = table.columns if isinstance(table.columns[0], str) else [col.name for col in table.columns]
            rows = []
            for row in table.rows:
                row_dict = dict(zip(columns, row))
                for k, v in row_dict.items():
                    if hasattr(v, 'isoformat'):
                        row_dict[k] = v.isoformat()
                rows.append(row_dict)
            
            results.append({
                "columns": columns,
                "row_count": len(rows),
                "rows": rows[:100]
            })
            
            if len(rows) > 100:
                results.append({"note": f"Showing first 100 of {len(rows)} rows"})
        
        return json.dumps(results, indent=2, default=str)
    
    elif response.status == LogsQueryStatus.PARTIAL:
        return f"Partial results returned. Error: {response.partial_error}"
    else:
        return f"Query failed with status: {response.status}"


@mcp.tool()
def query_logs(query: str, workspace_id: str = "", timespan: str = "P1D") -> str:
    """Execute a KQL query against an Azure Log Analytics workspace.

    Use this to query logs from VMs, containers, and other Azure resources.

    Common tables:
    - Syslog: Linux system logs
    - Perf: Performance counters (CPU, memory, disk)
    - Heartbeat: Agent heartbeat data
    - Event: Windows event logs
    - ContainerLog: Container stdout/stderr

    Example queries:
    - "Syslog | where SeverityLevel == 'err' | take 10"
    - "Perf | where ObjectName == 'Processor' | summarize avg(CounterValue) by Computer"
    - "Heartbeat | summarize LastHeartbeat = max(TimeGenerated) by Computer"

    Args:
        query: The KQL query to execute
        workspace_id: Log Analytics workspace ID (GUID). Uses environment var if empty.
        timespan: Time range in ISO 8601 duration format (e.g., PT1H, P1D). Default: P1D
    """
    ws_id = get_workspace_id(workspace_id if workspace_id else None)
    if not ws_id:
        return "Error: No workspace_id provided and LOG_ANALYTICS_WORKSPACE_ID not set."
    
    try:
        ts = parse_timespan(timespan)
        logger.info(f"Executing query on workspace {ws_id}: {query[:100]}...")
        
        response = logs_client.query_workspace(
            workspace_id=ws_id,
            query=query,
            timespan=ts
        )
        
        return format_query_results(response)
    
    except HttpResponseError as e:
        logger.error(f"Azure API error: {e}")
        return f"Azure API error: {e.message}\n\nMake sure you have 'Log Analytics Reader' role."
    except Exception as e:
        logger.error(f"Error executing query: {e}")
        return f"Error: {str(e)}"


@mcp.tool()
def list_tables(workspace_id: str = "") -> str:
    """List available tables in a Log Analytics workspace.
    
    Use this to discover what data is available before querying.

    Args:
        workspace_id: Log Analytics workspace ID (GUID). Uses environment var if empty.
    """
    ws_id = get_workspace_id(workspace_id if workspace_id else None)
    if not ws_id:
        return "Error: No workspace_id provided and LOG_ANALYTICS_WORKSPACE_ID not set."
    
    try:
        query = """
        search *
        | summarize Count = count() by $table
        | order by Count desc
        """
        
        response = logs_client.query_workspace(
            workspace_id=ws_id,
            query=query,
            timespan=timedelta(days=1)
        )
        
        return f"Available tables:\n{format_query_results(response)}"
    
    except HttpResponseError as e:
        return f"Azure API error: {e.message}"
    except Exception as e:
        return f"Error: {str(e)}"


@mcp.tool()
def analyze_errors(
    workspace_id: str = "",
    timespan: str = "PT1H",
    computer_filter: str = "",
    source_type: str = "linux_vm"
) -> str:
    """Analyze error patterns across resources in a Log Analytics workspace.

    Runs pre-built queries to:
    - Find error-level log entries
    - Identify which resources have the most errors
    - Show recent error messages

    Supported source types:
    - linux_vm: Linux VM Syslog errors (err, crit, alert, emerg)
    - windows_vm: Windows Event Log errors (Error, Critical levels)
    - container: Container stdout/stderr errors
    - azure_activity: Azure Activity Log failures

    Args:
        workspace_id: Log Analytics workspace ID (GUID). Uses environment var if empty.
        timespan: Time range in ISO 8601 duration format. Default: PT1H
        computer_filter: Optional filter to specific computer/resource name (partial match)
        source_type: Type of log source. Options: linux_vm, windows_vm, container, azure_activity
    """
    ws_id = get_workspace_id(workspace_id if workspace_id else None)
    if not ws_id:
        return "Error: No workspace_id provided and LOG_ANALYTICS_WORKSPACE_ID not set."
    
    source_configs = {
        "linux_vm": {
            "table": "Syslog",
            "error_filter": "SeverityLevel in ('err', 'crit', 'alert', 'emerg')",
            "group_by": "Computer",
            "filter_field": "Computer",
            "project_fields": "TimeGenerated, Computer, Facility, SeverityLevel, SyslogMessage",
            "description": "Linux VM Syslog"
        },
        "windows_vm": {
            "table": "Event",
            "error_filter": "EventLevelName in ('Error', 'Critical')",
            "group_by": "Computer",
            "filter_field": "Computer",
            "project_fields": "TimeGenerated, Computer, EventLog, EventLevelName, Source, RenderedDescription",
            "description": "Windows Event Log"
        },
        "container": {
            "table": "ContainerLog",
            "error_filter": "LogEntry contains 'error' or LogEntry contains 'Error' or LogEntry contains 'ERROR' or LogEntry contains 'exception' or LogEntry contains 'Exception'",
            "group_by": "ContainerID",
            "filter_field": "ContainerID",
            "project_fields": "TimeGenerated, ContainerID, Name, LogEntry",
            "description": "Container Logs"
        },
        "azure_activity": {
            "table": "AzureActivity",
            "error_filter": "ActivityStatusValue in ('Failed', 'Failure')",
            "group_by": "ResourceGroup",
            "filter_field": "Resource",
            "project_fields": "TimeGenerated, ResourceGroup, Resource, OperationNameValue, ActivityStatusValue, ActivitySubstatusValue",
            "description": "Azure Activity Log"
        }
    }
    
    if source_type not in source_configs:
        return f"Error: Invalid source_type '{source_type}'. Supported: {', '.join(source_configs.keys())}"
    
    config = source_configs[source_type]
    
    try:
        ts = parse_timespan(timespan)
        filter_clause = f'| where {config["filter_field"]} contains "{computer_filter}"' if computer_filter else ""
        
        summary_query = f"""
        {config["table"]}
        | where {config["error_filter"]}
        {filter_clause}
        | summarize ErrorCount = count() by {config["group_by"]}
        | order by ErrorCount desc
        """
        
        recent_query = f"""
        {config["table"]}
        | where {config["error_filter"]}
        {filter_clause}
        | project {config["project_fields"]}
        | order by TimeGenerated desc
        | take 20
        """
        
        summary_response = logs_client.query_workspace(workspace_id=ws_id, query=summary_query, timespan=ts)
        recent_response = logs_client.query_workspace(workspace_id=ws_id, query=recent_query, timespan=ts)
        
        return f"## {config['description']} Error Analysis\n\n### Errors by {config['group_by']}:\n{format_query_results(summary_response)}\n\n### Recent Errors:\n{format_query_results(recent_response)}"
    
    except HttpResponseError as e:
        return f"Azure API error: {e.message}"
    except Exception as e:
        return f"Error: {str(e)}"


@mcp.tool()
def analyze_linux_errors(workspace_id: str = "", timespan: str = "PT1H", computer_filter: str = "") -> str:
    """Analyze error patterns in Linux VM Syslog entries.

    Queries the Syslog table for err, crit, alert, and emerg severity levels.

    Args:
        workspace_id: Log Analytics workspace ID (GUID). Uses environment var if empty.
        timespan: Time range in ISO 8601 duration format. Default: PT1H
        computer_filter: Optional filter to specific computer name (partial match)
    """
    return analyze_errors(workspace_id, timespan, computer_filter, "linux_vm")


@mcp.tool()
def analyze_windows_errors(workspace_id: str = "", timespan: str = "PT1H", computer_filter: str = "") -> str:
    """Analyze error patterns in Windows Event Logs.

    Queries the Event table for Error and Critical event levels.

    Args:
        workspace_id: Log Analytics workspace ID (GUID). Uses environment var if empty.
        timespan: Time range in ISO 8601 duration format. Default: PT1H
        computer_filter: Optional filter to specific computer name (partial match)
    """
    return analyze_errors(workspace_id, timespan, computer_filter, "windows_vm")


@mcp.tool()
def analyze_container_errors(workspace_id: str = "", timespan: str = "PT1H", container_filter: str = "") -> str:
    """Analyze error patterns in container logs.

    Queries the ContainerLog table for entries containing error/exception keywords.

    Args:
        workspace_id: Log Analytics workspace ID (GUID). Uses environment var if empty.
        timespan: Time range in ISO 8601 duration format. Default: PT1H
        container_filter: Optional filter to specific container ID (partial match)
    """
    return analyze_errors(workspace_id, timespan, container_filter, "container")


@mcp.tool()
def analyze_azure_failures(workspace_id: str = "", timespan: str = "PT1H", resource_filter: str = "") -> str:
    """Analyze failed operations in Azure Activity Log.

    Queries the AzureActivity table for Failed operations.

    Args:
        workspace_id: Log Analytics workspace ID (GUID). Uses environment var if empty.
        timespan: Time range in ISO 8601 duration format. Default: PT1H
        resource_filter: Optional filter to specific resource name (partial match)
    """
    return analyze_errors(workspace_id, timespan, resource_filter, "azure_activity")


@mcp.tool()
def check_vm_health(workspace_id: str = "") -> str:
    """Check the health status of VMs reporting to Log Analytics.

    Shows:
    - Last heartbeat time for each VM
    - CPU and memory usage
    - Recent error count

    Args:
        workspace_id: Log Analytics workspace ID (GUID). Uses environment var if empty.
    """
    ws_id = get_workspace_id(workspace_id if workspace_id else None)
    if not ws_id:
        return "Error: No workspace_id provided and LOG_ANALYTICS_WORKSPACE_ID not set."
    
    try:
        query = """
        let Heartbeats = Heartbeat
        | summarize LastHeartbeat = max(TimeGenerated) by Computer
        | extend MinutesSinceHeartbeat = datetime_diff('minute', now(), LastHeartbeat);
        
        let CPUUsage = Perf
        | where ObjectName == 'Processor' and CounterName == '% Processor Time' and InstanceName == '_Total'
        | summarize AvgCPU = avg(CounterValue) by Computer;
        
        let MemoryUsage = Perf
        | where ObjectName == 'Memory' and CounterName == '% Used Memory'
        | summarize AvgMemory = avg(CounterValue) by Computer;
        
        let Errors = Syslog
        | where SeverityLevel in ('err', 'crit')
        | summarize ErrorCount = count() by Computer;
        
        Heartbeats
        | join kind=leftouter CPUUsage on Computer
        | join kind=leftouter MemoryUsage on Computer
        | join kind=leftouter Errors on Computer
        | project 
            Computer,
            LastHeartbeat,
            MinutesSinceHeartbeat,
            AvgCPU = coalesce(AvgCPU, 0.0),
            AvgMemory = coalesce(AvgMemory, 0.0),
            ErrorCount = coalesce(ErrorCount, 0)
        | order by MinutesSinceHeartbeat desc
        """
        
        response = logs_client.query_workspace(workspace_id=ws_id, query=query, timespan=timedelta(hours=1))
        return f"## VM Health Status\n\n{format_query_results(response)}"
    
    except HttpResponseError as e:
        return f"Azure API error: {e.message}"
    except Exception as e:
        return f"Error: {str(e)}"


if __name__ == "__main__":
    import sys
    import contextlib
    import uvicorn
    from starlette.applications import Starlette
    from starlette.routing import Route, Mount
    
    port = int(os.getenv("PORT", "8000"))
    host = os.getenv("HOST", "0.0.0.0")
    
    logger.info(f"Starting Log Analytics MCP Server on {host}:{port}")
    logger.info(f"MCP endpoint: http://{host}:{port}/mcp/")
    logger.info(f"Health endpoint: http://{host}:{port}/health")
    
    mcp.settings.streamable_http_path = "/"
    
    async def health_check(request):
        return JSONResponse({"status": "healthy", "server": "log-analytics-mcp"})
    
    class APIKeyMiddleware(BaseHTTPMiddleware):
        async def dispatch(self, request, call_next):
            if request.url.path == "/health":
                return await call_next(request)
            
            if API_KEY:
                provided_key = request.headers.get(API_KEY_HEADER)
                if not provided_key:
                    return JSONResponse({"error": "Missing API key"}, status_code=401)
                if not secrets.compare_digest(provided_key, API_KEY):
                    return JSONResponse({"error": "Invalid API key"}, status_code=403)
            
            return await call_next(request)
    
    @contextlib.asynccontextmanager
    async def lifespan(app: Starlette):
        async with mcp.session_manager.run():
            yield
    
    app = Starlette(
        debug=False,
        routes=[
            Route("/health", health_check),
            Mount("/mcp", app=mcp.streamable_http_app()),
        ],
        lifespan=lifespan,
    )
    
    app.add_middleware(APIKeyMiddleware)
    
    uvicorn.run(app, host=host, port=port)
