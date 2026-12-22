# encoding: ascii-8bit

# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'spec_helper'
require 'openc3/models/timeline_model'
require 'openc3/models/activity_model'

module OpenC3
  describe TimelineModel do
    before(:each) do
      mock_redis()
    end

    def generate_activity(name:, scope:, start:)
      t = Time.now
      start_time = t + (start * 60)
      end_time = t + ((start + 10) * 60)
      start = start_time.to_i
      stop = end_time.to_i
      kind = "COMMAND"
      data = { "test" => "test" }
      ActivityModel.new(
        name: name,
        scope: scope,
        start: start,
        stop: stop,
        kind: kind,
        data: data
      )
    end

    describe "initialize" do
      it "only accepts color as hex" do
        expect { TimelineModel.new(name: "foo", scope: "scope", color: "red") }.to raise_error(TimelineError)
        expect { TimelineModel.new(name: "foo", scope: "scope", color: "#FF0000") }.to_not raise_error
      end
    end

    describe "self.get" do
      it "returns a timeline model" do
        scope = "scope"
        model = TimelineModel.new(name: "foo", scope: scope)
        model.create()
        model = TimelineModel.new(name: "bar", scope: scope)
        model.create()
        timeline = TimelineModel.get(name: "foo", scope: scope)
        expect(timeline.name).to_not be_nil()
        expect(timeline.scope).to_not be_nil()
        expect(timeline.updated_at).to_not be_nil()
      end
    end

    describe "self.all" do
      it "returns all the timeline and values" do
        scope = "scope"
        model = TimelineModel.new(name: "foo", scope: scope)
        model.create()
        model = TimelineModel.new(name: "bar", scope: scope)
        model.create()
        all = TimelineModel.all()
        expect(all.empty?).to eql(false)
        expect(all.length).to eql(2)
        expect(all).to have_key("scope__TIMELINE__foo")
        expect(all).to have_key("scope__TIMELINE__bar")
      end
    end

    describe "self.all" do
      it "returns all the timeline and values" do
        model = TimelineModel.new(name: "test", scope: "a")
        model.create()
        model = TimelineModel.new(name: "test", scope: "b")
        model.create()
        all = TimelineModel.all()
        expect(all.empty?).to eql(false)
        expect(all.length).to eql(2)
        expect(all).to have_key("a__TIMELINE__test")
        expect(all).to have_key("b__TIMELINE__test")
      end
    end

    describe "self.names" do
      it "returns all the timeline names" do
        model = TimelineModel.new(name: "foo", scope: "SCOPE")
        model.create()
        model = TimelineModel.new(name: "bar", scope: "DEFAULT")
        model.create()
        names = TimelineModel.names()
        expect(names.empty?).to eql(false)
        expect(names.length).to eql(2)
        expect(names[0]).to include("bar")
        expect(names[1]).to include("foo")
      end
    end

    describe "Model contract" do
      before(:each) do
        TimelineModel.new(name: "foo", scope: "DEFAULT", color: "#FF0000").create()
        TimelineModel.new(name: "bar", scope: "DEFAULT", color: "#00FF00").create()
        TimelineModel.new(name: "foo", scope: "OTHER", color: "#FF0000").create()
      end

      it "self.all with a scope returns only that scope's timelines, keyed by name" do
        all = TimelineModel.all(scope: "DEFAULT")
        expect(all.keys).to contain_exactly("foo", "bar")
        expect(all["foo"]["scope"]).to eql("DEFAULT")
      end

      it "self.names with a scope returns only that scope's timeline names" do
        expect(TimelineModel.names(scope: "DEFAULT")).to eql(["bar", "foo"])
      end

      it "self.from_json reads the name from the json when not given" do
        json = { "name" => "foo", "color" => "#FF0000", "execute" => true, "shard" => 0, "scope" => "DEFAULT" }
        model = TimelineModel.from_json(json, scope: "DEFAULT")
        expect(model.name).to eql("DEFAULT__TIMELINE__foo")
        expect(model.as_json["name"]).to eql("foo")
      end

      it "self.get_model returns the timeline model or nil" do
        model = TimelineModel.get_model(name: "foo", scope: "DEFAULT")
        expect(model).to be_a(TimelineModel)
        expect(model.as_json["name"]).to eql("foo")
        expect(model.scope).to eql("DEFAULT")
        expect(TimelineModel.get_model(name: "missing", scope: "DEFAULT")).to be_nil
      end

      it "self.get_all_models returns that scope's timeline models" do
        models = TimelineModel.get_all_models(scope: "DEFAULT")
        expect(models.keys).to contain_exactly("foo", "bar")
        expect(models.values).to all(be_a(TimelineModel))
        expect(models.values.map(&:scope).uniq).to eql(["DEFAULT"])
      end

      it "self.filter only matches timelines in that scope" do
        result = TimelineModel.filter("color", "#FF0000", scope: "DEFAULT")
        expect(result.keys).to eql(["foo"])
      end
    end

    describe "self.delete" do
      it "delete force timeline" do
        name = "foobar"
        scope = "scope"
        TimelineModel.new(name: name, scope: scope).create()
        activity = generate_activity(name: name, scope: scope, start: 1)
        activity.create()
        ret = TimelineModel.delete(name: name, scope: scope, force: true)
        expect(ret).to eql(name)
        all = TimelineModel.all
        expect(all.empty?).to eql(true)
        expect(all.length).to eql(0)
      end
    end

    describe "self.delete" do
      name = "foobar"
      scope = "scope"

      before(:each) do
        TimelineModel.new(name: name, scope: scope).create()
      end

      after(:each) do
        TimelineModel.delete(name: name, scope: scope, force: true)
      end

      it "delete an empty timeline" do
        ret = TimelineModel.delete(name: name, scope: scope)
        expect(ret).to eql(name)
      end

      it "delete a timeline after all activities destroyed" do
        activity = generate_activity(name: name, scope: scope, start: 1)
        activity.create()
        score = activity.start
        ret = ActivityModel.destroy(name: name, scope: scope, score: score, uuid: activity.uuid)
        expect(ret).to eql(1)
        ret = TimelineModel.delete(name: name, scope: scope)
        expect(ret).to eql(name)
        all = TimelineModel.all
        expect(all.empty?).to eql(true)
        expect(all.length).to eql(0)
      end
    end

    describe "self.delete error" do
      it "tries to delete a timeline with activities on it" do
        name = "foobar"
        scope = "scope"
        TimelineModel.new(name: name, scope: scope).create()
        begin
          activity = generate_activity(name: name, scope: scope, start: 1)
          activity.create()
          expect {
            TimelineModel.delete(name: name, scope: scope)
          }.to raise_error(TimelineError)
        ensure
          TimelineModel.delete(name: name, scope: scope, force: true)
        end
      end
    end

    describe "notify" do
      it "adds a message to notify of a new timeline" do
        name = "foobar"
        scope = "scope"
        model = TimelineModel.new(name: name, scope: scope)
        model.create()
        model.notify(kind: "SCRIPT")
      end
    end

    describe "deploy" do
      it "generates a new microservice and topic" do
        s3 = instance_double("Aws::S3::Client")
        allow(Aws::S3::Client).to receive(:new).and_return(s3)
        name = "foobar"
        scope = "scope"
        model = TimelineModel.new(name: name, scope: scope)
        model.create()
        model.deploy()
      end
    end
  end
end
