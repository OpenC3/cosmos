#!/bin/bash

# Check for help flag
if [[ "$1" == "--help" ]] || [[ "$1" == "-h" ]]; then
  echo "Usage: openc3_setup.sh"
  echo ""
  echo "Sets up OpenC3 dependencies and downloads necessary certificates."
  echo ""
  echo "This script:"
  echo "  - Downloads cacert.pem from curl.se if not present"
  echo "  - Copies cacert.pem (plus cacert.local.pem, if present) to required service directories"
  echo "  - Verifies docker is installed"
  echo ""
  echo "Options:"
  echo "  -h, --help    Show this help message"
  exit 0
fi

set -e

# If your org has its own certificate authority, put it in cacert.local.pem in this folder before running
# This will allow docker to work through local SSL infrastructure such as decryption devices

if ! command -v docker &> /dev/null
then
  if command -v podman &> /dev/null
  then
    function docker() {
      podman "$@"
    }
  else
    echo "Neither docker nor podman found!!!"
    exit 1
  fi
fi

if [[ ! -f ./cacert.pem ]]; then
  if [[ -n "$SSL_CERT_FILE" ]]; then
    cp $SSL_CERT_FILE ./cacert.pem
    echo Using $SSL_CERT_FILE as cacert.pem
  else
    echo "Downloading cert from curl"
    curl -q -L --proto "=https" https://curl.se/ca/cacert.pem --output ./cacert.pem
    if [[ $? -ne 0 ]]; then
      echo "ERROR: Problem downloading cacert.pem file from https://curl.se/ca/cacert.pem" 1>&2
      echo "openc3_setup FAILED" 1>&2
      exit 1
    else
      echo "Successfully downloaded ./cacert.pem file from: https://curl.se/ca/cacert.pem"
    fi
  fi
else
  echo "Using existing ./cacert.pem"
fi

cp ./cacert.pem openc3-ruby/cacert.pem
if [[ -f ./cacert.local.pem ]]; then
  # Not copied from cacert.pem.bundle: build-ubi replaces cacert.pem after openc3.sh writes that
  { echo && cat ./cacert.local.pem; } >> openc3-ruby/cacert.pem
fi
cp openc3-ruby/cacert.pem openc3-redis/cacert.pem
cp openc3-ruby/cacert.pem openc3-traefik/cacert.pem
cp openc3-ruby/cacert.pem openc3-buckets/cacert.pem
cp openc3-ruby/cacert.pem openc3-tsdb/cacert.pem

docker --version
if [[ "$?" -ne 0 ]]; then
  echo "ERROR: docker is not installed, please install and try again." 1>&2
  echo "${0} FAILED" 1>&2
  exit 1
fi
