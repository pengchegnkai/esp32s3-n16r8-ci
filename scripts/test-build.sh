#!/bin/bash
# Simple test to verify build environment
set -e
set -x

echo "=== Test build environment ==="
echo "Date: $(date)"
echo "Working directory: $(pwd)"
echo "User: $(whoami)"
echo "Disk space:"
df -h .
echo "Memory:"
free -h
echo "CPU cores: $(nproc)"

echo ""
echo "=== Testing git clone ==="
mkdir -p test-clone
cd test-clone
git clone --depth 1 https://github.com/jcmvbkbc/esp-hosted.git -b ipc-5.1.1 esp-hosted-test 2>&1 | head -20
ls -la esp-hosted-test/ | head -10

echo ""
echo "=== Testing submodule init ==="
cd esp-hosted-test
git submodule update --init --depth 1 esp_hosted_ng/esp/esp_driver/esp-idf 2>&1 | head -20
ls -la esp_hosted_ng/esp/esp_driver/esp-idf/ | head -10

echo ""
echo "=== Test complete ==="
cd ../..
rm -rf test-clone
echo "All tests passed!"