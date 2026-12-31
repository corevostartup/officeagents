#!/bin/zsh
BASE="$HOME/Library/Application Support/OfficeAgents/VoxCPM2"
PROJ="/Users/cassio/Documents/Xcode Projects/OfficeAgents"
{
grep -rn "adjusted dtype\|bfloat16\|float32\|dtype" "$BASE/venv/lib/python3.11/site-packages/voxcpm/" | head -60
echo ---
"$BASE/venv/bin/python" -c "import inspect;from voxcpm import VoxCPM;print(inspect.signature(VoxCPM.from_pretrained));print(inspect.signature(VoxCPM.__init__))"
echo INSPECT_DONE
} > "$PROJ/vox-inspect.log" 2>&1
