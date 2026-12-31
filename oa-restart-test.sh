#!/bin/zsh
pkill -x OfficeAgents; sleep 3; open "/Users/cassio/Desktop/OfficeAgents.app"; sleep 5; pgrep -fl OfficeAgents > "/Users/cassio/Documents/Xcode Projects/OfficeAgents/oa-restart-test.out"; echo DONE >> "/Users/cassio/Documents/Xcode Projects/OfficeAgents/oa-restart-test.out"
