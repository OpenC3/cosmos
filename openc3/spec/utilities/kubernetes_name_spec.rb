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

require 'spec_helper'
require 'openc3/utilities/kubernetes_name'

module OpenC3
  describe KubernetesName do
    # Microservice name, Kubernetes name, service name. Python's
    # test_kubernetes_name.py checks the same values, so the names a Python
    # JsonApi connects to match the ones the services are created with.
    NAMES = [
      ['DEFAULT__INTERFACE__INST_INT', 'default-interface-inst-int', 'default-interface-inst-int-service'],
      ['DEFAULT__TIMELINE__Test Recur', 'default-timeline-test-recur-bb2dae30', 'default-timeline-test-recur-bb2dae30-service'],
      # A scope created before scopes had to start with a letter
      ['1SAT__USER__API', 'sat-user-api-b6a23938', 'sat-user-api-b6a23938-service'],
      ["DEFAULT__USER__#{'A' * 48}", "default-user-#{'a' * 48}", "default-user-#{'a' * 33}-6355bb1e-service"],
      ["DEFAULT__USER__#{'A' * 60}", "default-user-#{'a' * 33}-a2454b2b", "default-user-#{'a' * 33}-a2454b2b-service"],
      ['DEFAULT__TIMELINE__-Edge-', 'default-timeline-edge-0ee7f077', 'default-timeline-edge-0ee7f077-service'],
      ['DEFAULT__TIMELINE__Réseau', 'default-timeline-r-seau-8e6b98a7', 'default-timeline-r-seau-8e6b98a7-service'],
    ].freeze

    it 'names microservices the same way in Ruby and Python' do
      NAMES.each do |microservice_name, kubernetes_name, service_name|
        expect(KubernetesName.kubernetes_name(microservice_name)).to eql kubernetes_name
        expect(KubernetesName.service_name(microservice_name)).to eql service_name
      end
    end

    it 'only makes names Kubernetes accepts' do
      ['DEFAULT__TIMELINE__a.b/c:d', '9__USER__9', "#{'_' * 70}", 'DEFAULT__USER__É'].each do |microservice_name|
        name = KubernetesName.kubernetes_name(microservice_name)
        expect(name).to match(/\A[a-z]([-a-z0-9]*[a-z0-9])?\z/)
        expect(name.length).to be <= 63
        service = KubernetesName.service_name(microservice_name)
        expect(service).to match(/\A[a-z]([-a-z0-9]*[a-z0-9])?\z/)
        expect(service.length).to be <= 63
      end
    end

    it 'keeps names that only differ in refused characters distinct' do
      names = ['Test Recur', 'Test.Recur', 'Test_Recur'].map { |n| KubernetesName.kubernetes_name("DEFAULT__TIMELINE__#{n}") }
      expect(names.uniq.length).to eql 3
      services = ['1SAT__USER__API', 'SAT__USER__API'].map { |n| KubernetesName.service_name(n) }
      expect(services.uniq.length).to eql 2
    end

    it 'lowercases only ASCII letters like Python' do
      # The Kelvin sign lowercases to an ASCII "k" in Unicode, which would make
      # this name valid and unhashed here but not in Python
      expect(KubernetesName.kubernetes_name("DEFAULT__USER__K")).to match(/\Adefault-user-[0-9a-f]{8}\z/)
    end
  end
end
