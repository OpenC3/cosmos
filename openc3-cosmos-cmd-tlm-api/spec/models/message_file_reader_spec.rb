# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require "rails_helper"

RSpec.describe MessageFileReader, type: :model do
  let(:start_time) { 1748151200000000000 } # Sun May 25 2025 05:33:20 GMT+0000
  let(:end_time) { 1748152200000000000 } # Sun May 25 2025 05:50:00 GMT+0000
  let(:start_time_formatted) { 202505250533200000000 }
  let(:end_time_formatted) { 202505250550000000000 }
  let(:scope) { "DEFAULT" }

  before(:each) do
    # Mock BucketFileCache
    @bucket_file_cache = class_double("BucketFileCache")
    stub_const("BucketFileCache", @bucket_file_cache)
    allow(@bucket_file_cache).to receive(:hint)
    allow(@bucket_file_cache).to receive(:reserve).and_return(double("bucket_file", local_path: "/tmp/test.txt"))
    allow(@bucket_file_cache).to receive(:unreserve)

    # Mock OpenC3::BucketUtilities
    @bucket_utilities = class_double("OpenC3::BucketUtilities")
    stub_const("OpenC3::BucketUtilities", @bucket_utilities)
    allow(@bucket_utilities).to receive(:files_between_time).and_return([])

    # Mock MessageLogReader
    @message_log_reader = double("MessageLogReader")
    allow(MessageLogReader).to receive(:new).and_return(@message_log_reader)
    allow(@message_log_reader).to receive(:open)
    allow(@message_log_reader).to receive(:close)
    allow(@message_log_reader).to receive(:bucket_file).and_return(double("bucket_file"))
    allow(@message_log_reader).to receive(:next_entry_time).and_return(nil)
    allow(@message_log_reader).to receive(:read).and_return(nil)

    # Mock environment variable
    ENV["OPENC3_LOGS_BUCKET"] = "test-bucket"
  end

  after(:each) do
    ENV.delete("OPENC3_LOGS_BUCKET")
  end

  # Bucket path of a message log holding entries from first to last (nsec)
  def message_path(first, last = first)
    first_stamp = Time.from_nsec_from_epoch(first).getutc.strftime("%Y%m%d%H%M%S%N")
    last_stamp = Time.from_nsec_from_epoch(last).getutc.strftime("%Y%m%d%H%M%S%N")
    "DEFAULT/text_logs/openc3_log_messages/#{first_stamp[0..7]}/#{first_stamp}__#{last_stamp}__DEFAULT__messages.txt"
  end

  describe "#initialize" do
    it "initializes with start_time, end_time, and scope" do
      reader = MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope)
      expect(reader.instance_variable_get(:@scope)).to eq(scope)
      expect(reader.instance_variable_get(:@start_time)).to eq(start_time)
      expect(reader.instance_variable_get(:@end_time)).to eq(end_time)
      expect(reader.instance_variable_get(:@start_time_object)).to be_a(Time)
      expect(reader.instance_variable_get(:@end_time_object)).to be_a(Time)
      expect(reader.instance_variable_get(:@open_readers)).to eq([])
      expect(reader.instance_variable_get(:@extend_file_list)).to be_truthy
    end

    it "handles nil end_time" do
      reader = MessageFileReader.new(start_time: start_time, end_time: nil, scope: scope)
      expect(reader.instance_variable_get(:@start_time_object)).to be_a(Time)
      expect(reader.instance_variable_get(:@end_time_object)).to be_nil
    end

    it "builds file list and hints bucket cache" do
      file = message_path(start_time)
      expect(@bucket_utilities).to receive(:files_between_time).with(
        "test-bucket",
        "DEFAULT/text_logs/openc3_log_messages",
        Time.from_nsec_from_epoch(start_time),
        Time.from_nsec_from_epoch(end_time),
        file_suffix: ".txt",
        overlap: true
      ).and_return([file])
      expect(@bucket_file_cache).to receive(:hint).with([file])

      MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope)
    end
  end

  describe "#each" do
    let(:reader) { MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope) }

    it "yields log entries within time range" do
      log_entry = {"time" => start_time + 1000}
      allow(reader).to receive(:read).and_return(log_entry, nil)

      yielded_entries = []
      result = reader.each { |entry| yielded_entries << entry }

      expect(yielded_entries).to eq([log_entry])
      expect(result).to be_falsey
    end

    it "skips entries before start_time" do
      early_entry = {"time" => start_time - 1000}
      valid_entry = {"time" => start_time + 1000}
      allow(reader).to receive(:read).and_return(early_entry, valid_entry, nil)

      yielded_entries = []
      reader.each { |entry| yielded_entries << entry }

      expect(yielded_entries).to eq([valid_entry])
    end

    it "returns true when end_time is reached" do
      log_entry = {"time" => end_time + 1000}
      allow(reader).to receive(:read).and_return(log_entry)

      result = reader.each { |entry| }
      expect(result).to be_truthy
    end
  end

  describe "#read" do
    let(:reader) { MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope) }

    it "returns the next log entry" do
      expect(reader).to receive(:next_log_entry).and_return({"time" => start_time})

      result = reader.read
      expect(result).to eq({"time" => start_time})
    end
  end

  describe "#open_current_files" do
    let(:reader) { MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope) }

    before(:each) do
      reader.instance_variable_set(:@open_readers, [])
    end

    it "opens files when current time is appropriate" do
      file_path = "scope/logs/#{start_time}__#{end_time}__DEFAULT__INST__PARAMS__rt__raw.txt"
      reader.instance_variable_set(:@file_list, [file_path])

      bucket_file = double("bucket_file", local_path: "/tmp/test.txt")
      allow(@bucket_file_cache).to receive(:reserve).and_return(bucket_file)
      allow(reader).to receive(:get_file_times).and_return([Time.at(start_time / 1_000_000_000.0), Time.at(end_time / 1_000_000_000.0)])

      expect(MessageLogReader).to receive(:new).with(bucket_file).and_return(@message_log_reader)
      expect(@message_log_reader).to receive(:open).with("/tmp/test.txt")

      reader.open_current_files

      open_readers = reader.instance_variable_get(:@open_readers)
      expect(open_readers).to include(@message_log_reader)
    end

    it "doesn't list the bucket again" do
      reader.instance_variable_set(:@file_list, [])
      reader.instance_variable_set(:@extend_file_list, true)

      expect(reader).not_to receive(:build_file_list)

      expect(reader.open_current_files).to be false
    end
  end

  describe "#read extending the file list" do
    let(:reader) { MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope) }

    before(:each) do
      reader.instance_variable_set(:@open_readers, [])
    end

    it "extends file list when no files available and extend_file_list is true" do
      file = message_path(start_time)
      reader.instance_variable_set(:@file_list, [])
      reader.instance_variable_set(:@extend_file_list, true)

      expect(reader).to receive(:build_file_list) { reader.instance_variable_set(:@file_list, [file]) }
      expect(@bucket_file_cache).to receive(:reserve).with(file).and_return(double("bucket_file", local_path: "/tmp/test.txt"))

      reader.read

      expect(reader.instance_variable_get(:@extend_file_list)).to be_falsey
    end

    it "does not extend file list when extend_file_list is false" do
      reader.instance_variable_set(:@file_list, [])
      reader.instance_variable_set(:@extend_file_list, false)

      expect(reader).not_to receive(:build_file_list)

      reader.read
    end
  end

  describe "#next_log_entry" do
    let(:reader) { MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope) }

    it "returns entry from reader with earliest timestamp" do
      reader1 = double("reader1")
      reader2 = double("reader2")
      bucket_file1 = double("bucket_file1")
      bucket_file2 = double("bucket_file2")

      allow(reader1).to receive(:next_entry_time).and_return(1000)
      allow(reader1).to receive(:bucket_file).and_return(bucket_file1)
      allow(reader2).to receive(:next_entry_time).and_return(2000)
      allow(reader2).to receive(:bucket_file).and_return(bucket_file2)

      reader.instance_variable_set(:@open_readers, [reader1, reader2])

      log_entry = {"time" => "1000"}
      expect(reader1).to receive(:read).and_return(log_entry)

      result = reader.next_log_entry
      expect(result).to eq(log_entry)
    end

    it "closes readers that have no more entries" do
      reader1 = double("reader1")
      bucket_file1 = double("bucket_file1")

      allow(reader1).to receive(:next_entry_time).and_return(nil)
      allow(reader1).to receive(:bucket_file).and_return(bucket_file1)

      reader.instance_variable_set(:@open_readers, [reader1])

      expect(reader1).to receive(:close)
      expect(@bucket_file_cache).to receive(:unreserve).with(bucket_file1)

      result = reader.next_log_entry

      open_readers = reader.instance_variable_get(:@open_readers)
      expect(open_readers).to be_empty
    end

    it "updates current_time_object with entry time" do
      reader1 = double("reader1")
      bucket_file1 = double("bucket_file1")

      allow(reader1).to receive(:next_entry_time).and_return(1500)
      allow(reader1).to receive(:bucket_file).and_return(bucket_file1)

      reader.instance_variable_set(:@open_readers, [reader1])

      log_entry = {"time" => "1500"}
      allow(reader1).to receive(:read).and_return(log_entry)

      expect(Time).to receive(:from_nsec_from_epoch).with(1500)

      reader.next_log_entry
    end

    it "returns nil when no more files or readers available" do
      reader.instance_variable_set(:@open_readers, [])
      reader.instance_variable_set(:@file_list, [])

      result = reader.next_log_entry
      expect(result).to be_nil
    end
  end

  describe "opening files" do
    let(:reader) { MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope) }

    # Puts files in a fake logs bucket. files maps a bucket path to the entry
    # times (nsec) it holds. Tracks how many files are reserved at once.
    def serve_files(files)
      allow(@bucket_utilities).to receive(:files_between_time).and_return(files.keys)
      @reserved = 0
      @max_reserved = 0
      allow(@bucket_file_cache).to receive(:reserve) do |path|
        @reserved += 1
        @max_reserved = [@max_reserved, @reserved].max
        double(path, bucket_path: path, local_path: "/tmp/#{File.basename(path)}")
      end
      allow(@bucket_file_cache).to receive(:unreserve) { |_bucket_file| @reserved -= 1 }
      allow(MessageLogReader).to receive(:new) do |bucket_file|
        entries = files[bucket_file.bucket_path].map { |time| { "time" => time.to_s } }
        log_reader = double("MessageLogReader", bucket_file: bucket_file, open: nil, close: nil)
        allow(log_reader).to receive(:next_entry_time) { entries[0] && entries[0]["time"].to_i }
        allow(log_reader).to receive(:read) { entries.shift }
        log_reader
      end
    end

    def read_all_times(reader)
      times = []
      reader.each { |entry| times << entry["time"].to_i }
      times
    end

    it "opens a file before sending entries later than its start" do
      second = 1_000_000_000
      first_times = [start_time, start_time + (10 * second)]
      second_times = [start_time + (5 * second)]
      serve_files(
        message_path(first_times[0], first_times[-1]) => first_times,
        message_path(second_times[0]) => second_times,
      )

      expect(read_all_times(reader)).to eq([start_time, start_time + (5 * second), start_time + (10 * second)])
      expect(@max_reserved).to eq(2)
      expect(@reserved).to eq(0)
    end

    it "opens files one at a time when they don't overlap" do
      files = {}
      20.times do |minute|
        first = start_time + (minute * 60_000_000_000)
        times = [first, first + 30_000_000_000]
        files[message_path(times[0], times[-1])] = times
      end
      serve_files(files)

      times = read_all_times(reader)

      expect(times.length).to eq(34) # Entries past end_time aren't sent
      expect(times).to eq(times.sort)
      expect(@max_reserved).to be <= 2
    end

    it "only asks the cache to prefetch the next few files" do
      files = {}
      15.times { |minute| files[message_path(start_time + (minute * 60_000_000_000))] = [start_time + (minute * 60_000_000_000)] }
      serve_files(files)
      hinted = []
      allow(@bucket_file_cache).to receive(:hint) { |paths| hinted << paths }

      read_all_times(reader)

      expect(hinted).to_not be_empty
      hinted.each do |paths|
        expect(paths.length).to be <= MessageFileReader::PREFETCH_FILES
      end
      expect(hinted[0]).to eq(files.keys.first(MessageFileReader::PREFETCH_FILES))
    end

    it "keeps overlapping files open together to merge them in order" do
      files = {}
      4.times do |index|
        times = (0..3).map { |entry| start_time + index + (entry * 4) }
        files[message_path(times[0], times[-1])] = times
      end
      serve_files(files)

      times = read_all_times(reader)

      expect(times).to eq(times.sort)
      expect(times.length).to eq(16)
      expect(@max_reserved).to eq(4)
    end

    # See the matching StreamingObjectFileReader spec
    it "lists the bucket again on the read after the last listed file opens" do
      second = 1_000_000_000
      first_times = [start_time, start_time + (10 * second)]
      files = { message_path(first_times[0], first_times[-1]) => first_times }
      serve_files(files)
      allow(@bucket_utilities).to receive(:files_between_time) { files.keys }

      times = []
      reader.each do |entry|
        times << entry["time"].to_i
        # A message log finishes uploading after the stream starts
        files[message_path(start_time + (5 * second))] = [start_time + (5 * second)]
      end

      expect(times).to eq([start_time, start_time + (5 * second), start_time + (10 * second)])
    end

    it "asks the cache to prefetch the files found by listing again" do
      second = 1_000_000_000
      first_times = [start_time, start_time + (10 * second)]
      later_paths = [message_path(start_time + (20 * second)), message_path(start_time + (30 * second))]
      files = { message_path(first_times[0], first_times[-1]) => first_times }
      serve_files(files)
      allow(@bucket_utilities).to receive(:files_between_time) { files.keys }
      hinted = []
      allow(@bucket_file_cache).to receive(:hint) { |paths| hinted << paths }

      sent = 0
      reader.each do |_entry|
        files[later_paths[0]] = [start_time + (20 * second)]
        files[later_paths[1]] = [start_time + (30 * second)]
        # Listing again happens on the second read
        sent += 1
        break if sent == 2
      end

      expect(hinted).to include(later_paths)
    end
  end

  describe "PREFETCH_FILES" do
    around(:each) do |example|
      saved = ENV['OPENC3_STREAMING_PREFETCH_FILES']
      example.run
    ensure
      ENV['OPENC3_STREAMING_PREFETCH_FILES'] = saved
    end

    it "treats a negative setting as 0 so readers still build" do
      ENV['OPENC3_STREAMING_PREFETCH_FILES'] = '-1'
      expect(MessageFileReader.prefetch_files_setting).to eq(0)

      stub_const("MessageFileReader::PREFETCH_FILES", MessageFileReader.prefetch_files_setting)
      allow(@bucket_utilities).to receive(:files_between_time).and_return([message_path(start_time)])
      expect { MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope) }.to_not raise_error
    end
  end

  describe "#close" do
    let(:reader) { MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope) }

    # next_log_entry only unreserves a file once its reader runs out of entries.
    # Anything that ends the read early leaves the rest reserved, and a
    # reservation that is never released also blocks BucketFileCache from
    # aging the file out, so it stays on disk for the life of the process.
    it "releases files that are still open" do
      reader1 = double("reader1")
      reader2 = double("reader2")
      bucket_file1 = double("bucket_file1")
      bucket_file2 = double("bucket_file2")
      allow(reader1).to receive(:bucket_file).and_return(bucket_file1)
      allow(reader2).to receive(:bucket_file).and_return(bucket_file2)
      reader.instance_variable_set(:@open_readers, [reader1, reader2])

      expect(reader1).to receive(:close)
      expect(reader2).to receive(:close)
      expect(@bucket_file_cache).to receive(:unreserve).with(bucket_file1)
      expect(@bucket_file_cache).to receive(:unreserve).with(bucket_file2)

      reader.close

      expect(reader.instance_variable_get(:@open_readers)).to be_empty
    end

    it "does nothing when no files are open" do
      reader.instance_variable_set(:@open_readers, [])
      expect(@bucket_file_cache).to_not receive(:unreserve)
      expect { reader.close }.to_not raise_error
    end

    it "releases open files when each stops at the end time" do
      reader1 = double("reader1", close: nil)
      bucket_file1 = double("bucket_file1")
      allow(reader1).to receive(:bucket_file).and_return(bucket_file1)
      # Sits past @end_time so each returns on the first entry, before this
      # reader ever runs out and gets unreserved the normal way
      allow(reader1).to receive(:next_entry_time).and_return(end_time + 1)
      allow(reader1).to receive(:read).and_return({"time" => (end_time + 1).to_s})
      allow(reader).to receive(:open_current_files)
      reader.instance_variable_set(:@open_readers, [reader1])

      expect(@bucket_file_cache).to receive(:unreserve).with(bucket_file1)

      expect(reader.each { |_entry| }).to be true
      expect(reader.instance_variable_get(:@open_readers)).to be_empty
    end

    it "releases open files when the caller breaks out of each" do
      reader1 = double("reader1", close: nil)
      bucket_file1 = double("bucket_file1")
      allow(reader1).to receive(:bucket_file).and_return(bucket_file1)
      allow(reader1).to receive(:next_entry_time).and_return(start_time + 1)
      allow(reader1).to receive(:read).and_return({"time" => (start_time + 1).to_s})
      allow(reader).to receive(:open_current_files)
      reader.instance_variable_set(:@open_readers, [reader1])

      expect(@bucket_file_cache).to receive(:unreserve).with(bucket_file1)

      reader.each { |_entry| break } # How a cancelled stream unwinds

      expect(reader.instance_variable_get(:@open_readers)).to be_empty
    end
  end

  describe "#build_file_list" do
    let(:reader) { MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope) }

    before(:each) do
      # Reset the file list for testing
      reader.instance_variable_set(:@file_list, [])
      reader.instance_variable_set(:@historical_file_list, {})
    end

    it "calls BucketUtilities.files_between_time with correct parameters" do
      expect(@bucket_utilities).to receive(:files_between_time).with(
        "test-bucket",
        "DEFAULT/text_logs/openc3_log_messages",
        anything,
        anything,
        file_suffix: ".txt",
        overlap: false
      ).and_return([message_path(start_time), message_path(start_time + 1)])

      reader.build_file_list
    end

    it "sorts the file list" do
      files = [message_path(start_time + 3), message_path(start_time + 1), message_path(start_time + 2)]
      allow(@bucket_utilities).to receive(:files_between_time).and_return(files)

      reader.build_file_list
      file_list = reader.instance_variable_get(:@file_list)

      expect(file_list).to eq([files[1], files[2], files[0]])
    end

    # Merging needs start time order, which isn't the bucket path order when
    # files sit in different directories
    it "sorts the file list by start time rather than path" do
      late = message_path(start_time + 10)
      early = "DEFAULT/text_logs/openc3_log_messages/zzz/#{File.basename(message_path(start_time))}"
      allow(@bucket_utilities).to receive(:files_between_time).and_return([late, early])

      reader.build_file_list

      expect(reader.instance_variable_get(:@file_list)).to eq([early, late])
    end

    it "removes files that have been seen before" do
      files = [message_path(start_time + 1), message_path(start_time + 2), message_path(start_time + 3)]
      allow(@bucket_utilities).to receive(:files_between_time).and_return(files)

      # Mark the second file as already seen
      reader.instance_variable_set(:@historical_file_list, { files[1] => true })

      reader.build_file_list
      file_list = reader.instance_variable_get(:@file_list)

      expect(file_list).to eq([files[0], files[2]])
    end

    it "marks new files as seen in historical_file_list" do
      files = [message_path(start_time + 1), message_path(start_time + 2)]
      allow(@bucket_utilities).to receive(:files_between_time).and_return(files)

      reader.build_file_list
      historical_list = reader.instance_variable_get(:@historical_file_list)

      expect(historical_list[files[0]]).to be_truthy
      expect(historical_list[files[1]]).to be_truthy
    end
  end

  describe "#get_file_times" do
    let(:reader) { MessageFileReader.new(start_time: start_time, end_time: end_time, scope: scope) }

    it "parses file timestamps from bucket path" do
      bucket_path = "scope/logs/#{start_time_formatted}__#{end_time_formatted}__DEFAULT__INST__PARAMS__rt__raw.txt"

      start_time_obj = Time.from_nsec_from_epoch(start_time)
      end_time_obj = Time.from_nsec_from_epoch(end_time)

      file_start_time, file_end_time = reader.get_file_times(bucket_path)

      expect(file_start_time).to eq(start_time_obj)
      expect(file_end_time).to eq(end_time_obj)
    end
  end
end
