#!/bin/bash

################################################
# Update Git Repo like a boss
################################################
echo
echo "Usage: ./get-fetch.sh"
echo
echo "Get the latest files from a github repo"
echo
git fetch origin && git reset --hard origin
echo
#Go Ducks!
