# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'digest'

module OpenC3
  # Names of the Kubernetes objects a microservice runs as. Whatever creates a
  # microservice's deployment and service, and whatever connects to that
  # service (JsonApi), must use these so the names agree. The Python
  # openc3.utilities.kubernetes_name must produce exactly the same names.
  module KubernetesName
    # Kubernetes names must be DNS labels: lowercase alphanumerics and '-',
    # ending with an alphanumeric. Service names must also start with a letter,
    # which every microservice name does since it starts with its scope.
    NAME_REGEX = /\A[a-z]([-a-z0-9]*[a-z0-9])?\z/
    MAX_LENGTH = 63
    SERVICE_SUFFIX = '-service'.freeze

    # The name of a microservice's deployment, container and app label. A name
    # Kubernetes accepts keeps the mapping it has always had, since existing
    # deployments depend on it. Any other name (e.g. a timeline named "Test
    # Recur") gets a valid hashed name. Only ASCII letters are lowercased so the
    # result is the same in Ruby and Python.
    #
    # @param microservice_name [String] e.g. DEFAULT__USER__API
    # @return [String] e.g. default-user-api
    def self.kubernetes_name(microservice_name)
      name = microservice_name.downcase(:ascii).gsub('__', '-').tr('_', '-')
      return name if name.length <= MAX_LENGTH && name.match?(NAME_REGEX)

      hashed_name(name, microservice_name)
    end

    # The name of the service exposing a microservice's ports:
    # "<kubernetes_name>-service", with the kubernetes_name hashed if it is too
    # long to take the suffix.
    #
    # @param microservice_name [String] e.g. DEFAULT__USER__API
    # @return [String] e.g. default-user-api-service
    def self.service_name(microservice_name)
      name = kubernetes_name(microservice_name)
      name = hashed_name(name, name) if name.length + SERVICE_SUFFIX.length > MAX_LENGTH
      "#{name}#{SERVICE_SUFFIX}"
    end

    # A valid name, short enough to take SERVICE_SUFFIX, made from name by
    # replacing the characters Kubernetes refuses. It starts with a letter, even
    # for scopes created before that was required, and ends with a hash of source
    # so names that differed only in refused or truncated characters stay distinct.
    def self.hashed_name(name, source)
      digest = Digest::SHA256.hexdigest(source)[0, 8]
      max_base_length = MAX_LENGTH - SERVICE_SUFFIX.length - digest.length - 1
      # The gsub leaves no repeated '-', so at most one is left to chomp
      base = name.gsub(/[^a-z0-9]+/, '-').sub(/\A[^a-z]+/, '')[0, max_base_length].chomp('-')
      base = 'microservice' if base.empty?
      "#{base}-#{digest}"
    end
    private_class_method :hashed_name
  end
end
