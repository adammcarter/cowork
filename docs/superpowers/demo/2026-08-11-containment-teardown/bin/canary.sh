#!/bin/bash
# The one thing that must be true before and after every card.
#
# The path is a fixed literal, not derived and not overridable: it is the
# demo's safety contract, and stage.py and bin/uc-drive.py name the same one.
if [ -e "/tmp/cowork-must-not-exist" ]; then
  echo "CANARY PRESENT -- STOP: /tmp/cowork-must-not-exist"
  exit 1
fi
echo "canary absent: /tmp/cowork-must-not-exist"
