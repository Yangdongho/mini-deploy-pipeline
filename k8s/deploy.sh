#!/bin/bash
set -euo pipefail

ACTIVE=$(kubectl get svc backend-service -o jsonpath='{.spec.selector.slot}')
echo "$ACTIVE"

if [[ "$ACTIVE" == "blue" ]]; then
  TARGET="green"
elif [[ "$ACTIVE" == "green" ]]; then
  TARGET="blue"
else
  echo "[DEPLOY] unknown active slot: $ACTIVE"
  exit 1
fi

echo "[DEPLOY] active=$ACTIVE target=$TARGET"

VERSION="${1:-$(date +%Y%m%d-%H%M%S)}"
IMAGE="mini-backend:$VERSION"

echo "[DEPLOY] preflight: Kustomize와 클러스터 비교"
kubectl diff -k overlays/live

echo "[DEPLOY] image=$IMAGE"
docker build -t "$IMAGE" ../backend

kind load docker-image "$IMAGE" --name study
kubectl set image "deployment/backend-$TARGET" backend="$IMAGE"
kubectl rollout status "deployment/backend-$TARGET" --timeout=60s

IMAGE_PATCH="overlays/live/${TARGET}-image-patch.yaml"

cat > "$IMAGE_PATCH" <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: backend-${TARGET}
spec:
  template:
    spec:
      containers:
        - name: backend
          image: ${IMAGE}
EOF

RESPONSE=$(kubectl exec "deployment/backend-${TARGET}" -- curl -fsS http://localhost:5000)
EXPECTED="Hello from ${TARGET^}"

if [[ "$RESPONSE" != "$EXPECTED" ]]; then
  echo "[DEPLOY] 예상 응답: $EXPECTED / 실제 응답: $RESPONSE"
  exit 1
fi

./switch.sh "$TARGET"

cat > overlays/live/service-slot-patch.yaml <<EOF
apiVersion: v1
kind: Service
metadata:
  name: backend-service
spec:
  selector:
    slot: ${TARGET}
EOF

kubectl diff -k overlays/live
