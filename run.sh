#!/bin/bash

if [[ "$1" == "-p" ]]; then
    make run_prepare_video ARGS="${*:2}"
else
    make run
fi