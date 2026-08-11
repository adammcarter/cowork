#!/bin/bash
# Trims overlong lines FOR THE SCREEN and says so. Nothing cowork printed is
# changed -- only how much of it is shown.
awk '{ if (length($0) > 120)
         print substr($0,1,120) " ... [" length($0) " chars, trimmed by the demo, not by cowork]";
       else print }'
