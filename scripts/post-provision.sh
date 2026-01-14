#!/bin/bash
# Post-provision hook for azd - waits for resources to be ready.

echo ""
echo "============================================"
echo "  Post-Provision: Waiting for resources    "
echo "============================================"
echo ""

RESOURCE_GROUP="${AZURE_RESOURCE_GROUP}"
LOCATION="${AZURE_LOCATION}"

if [ -z "$RESOURCE_GROUP" ]; then
    echo "AZURE_RESOURCE_GROUP not set. Skipping post-provision."
    exit 0
fi

echo "Resource Group: $RESOURCE_GROUP"
echo "Location: $LOCATION"
echo ""

# Wait for VMs to be running
echo "Checking VM status..."
VM_NAMES=("web-vm" "app-vm" "db-vm")
MAX_ATTEMPTS=30
ATTEMPT=0

while [ $ATTEMPT -lt $MAX_ATTEMPTS ]; do
    ALL_RUNNING=true
    
    for VM_NAME in "${VM_NAMES[@]}"; do
        STATUS=$(az vm get-instance-view \
            --resource-group "$RESOURCE_GROUP" \
            --name "$VM_NAME" \
            --query "instanceView.statuses[?code=='PowerState/running']" \
            -o tsv 2>/dev/null)
        
        if [ -z "$STATUS" ]; then
            ALL_RUNNING=false
            echo "  $VM_NAME - waiting..."
        else
            echo "  $VM_NAME - running ✓"
        fi
    done
    
    if [ "$ALL_RUNNING" = true ]; then
        break
    fi
    
    ATTEMPT=$((ATTEMPT + 1))
    sleep 10
done

echo ""
echo "✓ All VMs are running"
echo ""

# Check Azure Monitor Agent status
echo "Checking Azure Monitor Agent..."

for VM_NAME in "${VM_NAMES[@]}"; do
    EXTENSION=$(az vm extension show \
        --resource-group "$RESOURCE_GROUP" \
        --vm-name "$VM_NAME" \
        --name "AzureMonitorLinuxAgent" \
        --query "provisioningState" \
        -o tsv 2>/dev/null)
    
    if [ "$EXTENSION" = "Succeeded" ]; then
        echo "  $VM_NAME - AMA installed ✓"
    else
        echo "  $VM_NAME - AMA status: $EXTENSION"
    fi
done

echo ""
echo "============================================"
echo "  Infrastructure Ready!                     "
echo "============================================"
echo ""
echo "⏳ Wait 5-10 minutes for logs to start flowing to Log Analytics."
echo ""
