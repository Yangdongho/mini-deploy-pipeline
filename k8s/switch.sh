#!/usr/bin/env bash
set -euo pipefail

TARGET="${1:-}"

if [[ "$TARGET" != "blue" && "$TARGET" != "green" ]]; then
  echo "Usage: $0 {blue|green}"
  exit 1
fi

SERVICE="backend-service"
DEPLOYMENT="backend-$TARGET"

echo "[SWITCH] target=$TARGET"

echo "[SWITCH] checking target deployment"
kubectl rollout status "deployment/$DEPLOYMENT" --timeout=60s

DESIRED=$(kubectl get deployment "$DEPLOYMENT" \
  -o jsonpath='{.spec.replicas}')

AVAILABLE=$(kubectl get deployment "$DEPLOYMENT" \
  -o jsonpath='{.status.availableReplicas}')

AVAILABLE="${AVAILABLE:-0}"

echo "[SWITCH] desired=$DESIRED available=$AVAILABLE"

if (( DESIRED < 1 || AVAILABLE < 1 )); then
  echo "[SWITCH] target deployment has no available pods"
  exit 1
fi

TARGET_RESPONSE=$(kubectl exec "deployment/$DEPLOYMENT" -- \
  curl -fsS http://127.0.0.1:5000/)

echo "[SWITCH] target response=$TARGET_RESPONSE"

CURRENT=$(kubectl get service "$SERVICE" \
  -o jsonpath='{.spec.selector.slot}')

echo "[SWITCH] current=$CURRENT"

if [[ "$CURRENT" == "$TARGET" ]]; then
  echo "[SWITCH] $TARGET is already active"
  exit 0
fi

if [[ "$CURRENT" != "blue" && "$CURRENT" != "green" ]]; then
  echo "[SWITCH] unknown current slot: $CURRENT"
  exit 1
fi

echo "[SWITCH] changing selector: $CURRENT -> $TARGET"

kubectl patch service "$SERVICE" \
  --type=merge \
  -p "{\"spec\":{\"selector\":{\"slot\":\"$TARGET\"}}}"

for attempt in {1..10}; do
  SERVICE_RESPONSE=$(kubectl exec "deployment/$DEPLOYMENT" -- \
    curl -fsS "http://$SERVICE/" 2>/dev/null || true)

  if [[ "$SERVICE_RESPONSE" == "$TARGET_RESPONSE" ]]; then
    echo "[SWITCH] service response=$SERVICE_RESPONSE"
    echo "[SWITCH] complete active=$TARGET"
    exit 0
  fi

  echo "[SWITCH] waiting for endpoint update ($attempt/10)"
  sleep 1
done

echo "[SWITCH] verification failed; rolling back to $CURRENT"

kubectl patch service "$SERVICE" \
  --type=merge \
  -p "{\"spec\":{\"selector\":{\"slot\":\"$CURRENT\"}}}"

exit 1
