#!/bin/sh
# glassbar diagnostics probe — one compact JSON line on stdout:
#   {"cpu":69,"gpu":49,"ram":"2.6G","disk":"545G"}
# cpu = k10temp Tctl (°C), gpu = amdgpu edge (°C), ram = used, human GB,
# disk = available space on the root partition.
ram=$(free -m | awk '/^Mem:/{printf "%.1fG", $3/1024}')
disk=$(df -h --output=avail / | awk 'NR==2{gsub(/ /,""); print}')
sensors -j 2>/dev/null | jq -c --arg ram "$ram" --arg disk "$disk" '
  with_entries(.key |= split("-")[0])
  | { cpu: ((.k10temp.Tctl.temp1_input  // 0) | round),
      gpu: ((.amdgpu.edge.temp1_input   // 0) | round),
      ram: $ram, disk: $disk }'
