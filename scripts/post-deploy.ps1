<#
.SYNOPSIS
    Post-deploy hook for azd - displays MCP configuration instructions.
#>

Write-Host ""
Write-Host "============================================" -ForegroundColor Green
Write-Host "  🎉 Deployment Complete!                  " -ForegroundColor Green
Write-Host "============================================" -ForegroundColor Green
Write-Host ""

# Get outputs from azd env
$mcpServerUrl = $env:MCP_SERVER_URL
$mcpServerEndpoint = $env:MCP_SERVER_ENDPOINT
$mcpApiKey = $env:MCP_API_KEY
$workspaceName = $env:LOG_ANALYTICS_WORKSPACE_NAME
$workspaceId = $env:LOG_ANALYTICS_WORKSPACE_ID
$resourceGroup = $env:AZURE_RESOURCE_GROUP

Write-Host "Resource Group:    $resourceGroup" -ForegroundColor White
Write-Host "Log Analytics:     $workspaceName" -ForegroundColor White
Write-Host ""
Write-Host "MCP Server URL:    $mcpServerUrl" -ForegroundColor Cyan
Write-Host "MCP Endpoint:      $mcpServerEndpoint" -ForegroundColor Cyan
Write-Host "API Key:           $mcpApiKey" -ForegroundColor Yellow
Write-Host ""

Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  Configure Azure SRE Agent                " -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "1. In SRE Agent Portal, go to Settings → MCP Connections" -ForegroundColor White
Write-Host ""
Write-Host "2. Add a new connection:" -ForegroundColor White
Write-Host "   Name:           LogAnalyticsMCP" -ForegroundColor Gray
Write-Host "   URL:            $mcpServerEndpoint" -ForegroundColor Gray
Write-Host "   Transport:      HTTP (Streamable)" -ForegroundColor Gray
Write-Host "   Auth Header:    X-API-Key" -ForegroundColor Gray
Write-Host "   API Key:        $mcpApiKey" -ForegroundColor Gray
Write-Host ""
Write-Host "3. Create a subagent that uses this MCP connection" -ForegroundColor White
Write-Host ""

Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  Test the MCP Server                      " -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Health check:" -ForegroundColor White
Write-Host "  curl $mcpServerUrl/health" -ForegroundColor Gray
Write-Host ""
Write-Host "Test query (requires API key):" -ForegroundColor White
Write-Host "  curl -X POST $mcpServerEndpoint \" -ForegroundColor Gray
Write-Host "    -H 'Content-Type: application/json' \" -ForegroundColor Gray
Write-Host "    -H 'X-API-Key: $mcpApiKey'" -ForegroundColor Gray
Write-Host ""

Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  Next Steps                               " -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "1. Wait 5-10 minutes for logs to start flowing" -ForegroundColor White
Write-Host ""
Write-Host "2. Verify logs are being collected:" -ForegroundColor White
Write-Host "   az monitor log-analytics query -w $workspaceId --analytics-query 'Heartbeat | take 5'" -ForegroundColor Gray
Write-Host ""
Write-Host "3. Try asking SRE Agent:" -ForegroundColor White
Write-Host "   'Check the health of VMs in my private network'" -ForegroundColor Cyan
Write-Host ""
Write-Host "4. Inject a failure for testing:" -ForegroundColor White
Write-Host "   azd hooks run inject-failure" -ForegroundColor Gray
Write-Host ""
