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
require 'openc3/io/json_api'

module OpenC3
  describe JsonApi do
    # Build the URL without connecting
    let(:api) { JsonApi.allocate }

    describe '#_generate_url on Kubernetes' do
      around do |example|
        saved = ENV.to_h
        ENV.delete('OPENC3_OPERATOR_HOSTNAME')
        ENV['KUBERNETES_SERVICE_HOST'] = '10.0.0.1'
        example.run
      ensure
        ENV.replace(saved)
      end

      it 'connects to the service of a scope microservice' do
        url = api._generate_url(microservice_name: 'API', prefix: 'api', port: 7777, scope: 'DEFAULT')
        expect(url).to eql 'http://default-user-api-service:7777/api'
      end

      it 'connects to the service a microservice with a name Kubernetes refuses is created with' do
        # Too long for the service suffix
        url = api._generate_url(microservice_name: 'A' * 48, prefix: '/api', port: 7777, scope: 'DEFAULT')
        expect(url).to eql "http://default-user-#{'a' * 33}-6355bb1e-service:7777/api"
        url = api._generate_url(microservice_name: 'My Api', prefix: '/api', port: 7777, scope: 'DEFAULT')
        expect(url).to eql "http://#{KubernetesName.service_name('DEFAULT__USER__MY API')}:7777/api"
      end

      it 'connects to the service of the uppercase name the microservice is stored with' do
        # MicroserviceModel.handle_config uppercases the name, and the hash in a
        # hashed name depends on case
        url = api._generate_url(microservice_name: 'a' * 48, prefix: '/api', port: 7777, scope: 'default')
        expect(url).to eql "http://default-user-#{'a' * 33}-6355bb1e-service:7777/api"
        url = api._generate_url(microservice_name: 'my.api', prefix: '/api', port: 7777, scope: 'DEFAULT')
        expect(url).to eql "http://#{KubernetesName.service_name('DEFAULT__USER__MY.API')}:7777/api"
      end

      it 'treats a hostname as the microservice name' do
        url = api._generate_url(microservice_name: 'API', prefix: '/api', port: 7777, hostname: "DEFAULT__USER__#{'A' * 48}")
        expect(url).to eql "http://default-user-#{'a' * 33}-6355bb1e-service:7777/api"
      end
    end

    describe '#_generate_url outside Kubernetes' do
      around do |example|
        saved = ENV.to_h
        ENV.delete('KUBERNETES_SERVICE_HOST')
        example.run
      ensure
        ENV.replace(saved)
      end

      it 'connects to the operator' do
        ENV.delete('OPENC3_OPERATOR_HOSTNAME')
        url = api._generate_url(microservice_name: 'API', prefix: '/api', port: 7777, scope: 'DEFAULT')
        expect(url).to eql 'http://openc3-operator:7777/api'
        ENV['OPENC3_OPERATOR_HOSTNAME'] = 'openc3-operator-1'
        url = api._generate_url(microservice_name: 'API', prefix: '/api', port: 7777, scope: 'DEFAULT')
        expect(url).to eql 'http://openc3-operator-1:7777/api'
      end
    end
  end
end
