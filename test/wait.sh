#!/bin/bash
# wait.sh <dir> <regex> <seconds>  Waits for text on the VM's serial console.
for ((i=0;i<$3;i++)); do grep -aqE "$2" "$1/serial.log" 2>/dev/null && { echo "$1: seen after ${i}s"; exit 0; }; sleep 1; done
echo "$1: NOT SEEN: $2"; exit 1
