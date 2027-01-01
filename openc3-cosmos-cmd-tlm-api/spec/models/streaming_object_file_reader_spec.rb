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

RSpec.describe StreamingObjectFileReader, type: :model do
  let(:start_time) { Time.at(1748151200) }
  let(:end_time) { Time.at(1748152200) }
  let(:scope) { "DEFAULT" }
  let(:collection) do
    double(
      "StreamingObjectCollection",
      target_info: [["INST__TLM__RAW"], start_time, end_time, {}],
      apply_last_offsets: nil,
    )
  end
  let(:reader) { StreamingObjectFileReader.new(collection, scope: scope) }

  before(:each) do
    @bucket_file_cache = class_double("BucketFileCache")
    stub_const("BucketFileCache", @bucket_file_cache)
    allow(@bucket_file_cache).to receive(:hint)
    allow(@bucket_file_cache).to receive(:unreserve)

    @bucket_utilities = class_double("OpenC3::BucketUtilities")
    stub_const("OpenC3::BucketUtilities", @bucket_utilities)
    allow(@bucket_utilities).to receive(:files_between_time).and_return([])
  end

  # Builds a reader double sitting on a single packet at the given time
  def log_reader(time, bucket_file)
    packet = double("packet", packet_time: time, packet_name: "HEALTH_STATUS")
    double(
      "BufferedPacketLogReader",
      next_packet_time: time,
      buffered_read: packet,
      bucket_file: bucket_file,
      last_offsets: {},
      close: nil,
    )
  end

  def bucket_file(name)
    double(name, topic_prefix: "DEFAULT__TELEMETRY__{INST}")
  end

  # Bucket path of a log file holding packets from first to last, named the
  # way PacketLogWriter names them
  def log_path(target, first, last, mode: "rt")
    first_stamp = first.getutc.strftime("%Y%m%d%H%M%S%N")
    last_stamp = last.getutc.strftime("%Y%m%d%H%M%S%N")
    "DEFAULT/raw_logs/tlm/#{target}/#{first_stamp[0..7]}/#{first_stamp}__#{last_stamp}__DEFAULT__#{target}__ALL__#{mode}__raw.bin.gz"
  end

  # Puts files in a fake logs bucket. files maps a bucket path to the packet
  # times it holds. Tracks how many files are reserved at once in @max_reserved.
  def serve_files(files)
    allow(@bucket_utilities).to receive(:files_between_time) do |_bucket, prefix, *_args, **_kwargs|
      files.keys.select { |path| path.start_with?("#{prefix}/") }
    end
    @reserved = 0
    @max_reserved = 0
    @reserved_paths = []
    allow(@bucket_file_cache).to receive(:reserve) do |path|
      @reserved += 1
      @max_reserved = [@max_reserved, @reserved].max
      @reserved_paths << path
      target = path.split("/")[3]
      double(path, bucket_path: path, local_path: "/tmp/#{File.basename(path)}", topic_prefix: "DEFAULT__TELEMETRY__{#{target}}")
    end
    allow(@bucket_file_cache).to receive(:unreserve) { |_bucket_file| @reserved -= 1 }
    allow(OpenC3::BufferedPacketLogReader).to receive(:new) do |bucket_file|
      packets = files[bucket_file.bucket_path].map do |time|
        double("packet", packet_time: time, packet_name: "HEALTH_STATUS")
      end
      log_reader = double("BufferedPacketLogReader", bucket_file: bucket_file, last_offsets: {}, open: nil, close: nil)
      allow(log_reader).to receive(:next_packet_time) { |*| packets[0]&.packet_time }
      allow(log_reader).to receive(:buffered_read) { |*| packets.shift }
      log_reader
    end
  end

  def read_all_times(reader)
    times = []
    reader.each { |packet, _topic| times << packet.packet_time }
    times
  end

  describe "opening files" do
    let(:collection) do
      double(
        "StreamingObjectCollection",
        target_info: [["INST__TLM__RAW", "INST2__TLM__RAW"], start_time, end_time, {}],
        apply_last_offsets: nil,
      )
    end

    # One minute log files (TLM_LOG_CYCLE_TIME 60) for two targets, a packet
    # every 10 seconds
    def minute_files(target, count)
      files = {}
      count.times do |minute|
        first = start_time + (minute * 60)
        times = (0..5).map { |index| first + (index * 10) }
        files[log_path(target, times[0], times[-1])] = times
      end
      files
    end

    # Sorting the file list by bucket path puts every INST file ahead of every
    # INST2 file. The reader then didn't reach INST2 until it had opened the
    # last INST file, and at that point opened every INST2 file in the range at
    # once and sent INST2's packets after INST's.
    it "opens only the files that overlap the read time across targets" do
      files = minute_files("INST", 10).merge(minute_files("INST2", 10))
      serve_files(files)

      times = read_all_times(reader)

      expect(times.length).to eq(120)
      expect(times).to eq(times.sort)
      # One file per target, plus the next one while a file is being closed
      expect(@max_reserved).to be <= 4
      expect(@reserved_paths.length).to eq(20)
      expect(@reserved).to eq(0)
    end

    it "opens a file before sending packets later than its start" do
      # The rt file holds packets at 0 and 10; the stored file starts at 5
      rt_times = [start_time, start_time + 10]
      stored_times = [start_time + 5]
      serve_files(
        log_path("INST", rt_times[0], rt_times[-1]) => rt_times,
        log_path("INST", stored_times[0], stored_times[-1], mode: "stored") => stored_times,
      )

      expect(read_all_times(reader)).to eq([start_time, start_time + 5, start_time + 10])
    end

    it "only asks the cache to prefetch the next few files" do
      files = minute_files("INST", 15)
      serve_files(files)
      hinted = []
      allow(@bucket_file_cache).to receive(:hint) { |paths| hinted << paths }

      read_all_times(reader)

      expect(hinted).to_not be_empty
      hinted.each do |paths|
        expect(paths.length).to be <= StreamingObjectFileReader::PREFETCH_FILES
      end
      expect(hinted[0]).to eq(files.keys.first(StreamingObjectFileReader::PREFETCH_FILES))
    end

    # Stored files written during a long playback can all overlap. A correct
    # merge needs every one of them open together.
    it "keeps overlapping files open together to merge them in order" do
      files = {}
      4.times do |index|
        times = (0..3).map { |packet| start_time + index + (packet * 4) }
        files[log_path("INST", times[0], times[-1], mode: "stored")] = times
      end
      serve_files(files)

      times = read_all_times(reader)

      expect(times).to eq(times.sort)
      expect(times.length).to eq(16)
      expect(@max_reserved).to eq(4)
    end

    # A stored file holds a batch of one packet type followed by a batch of the
    # next, so the time goes back by more than BufferedPacketLogReader reorders
    it "reads packets in range that follow packets past the end time" do
      past_end = (1..20).map { |index| end_time + index }
      in_range = [start_time + 1, start_time + 2]
      times = [start_time] + past_end + in_range
      serve_files(log_path("INST", times.min, times.max, mode: "stored") => times)

      sent = []
      done = reader.each { |packet, _topic| sent << packet.packet_time }

      expect(sent).to eq([start_time] + in_range)
      expect(done).to be true # Callers use this to know they are done reading
      expect(@reserved).to eq(0)
    end

    # The bucket is listed once more after every listed file has been opened.
    # That has to wait for the next read, so files uploaded while the stream
    # runs are found. Listing again before the first packet goes out finds
    # nothing new.
    it "lists the bucket again on the read after the last listed file opens" do
      rt_times = [start_time, start_time + 10]
      stored_path = log_path("INST", start_time + 5, start_time + 5, mode: "stored")
      files = { log_path("INST", rt_times[0], rt_times[-1]) => rt_times }
      serve_files(files)

      times = []
      reader.each do |packet, _topic|
        times << packet.packet_time
        # The stored file finishes uploading after the stream starts
        files[stored_path] = [start_time + 5]
      end

      expect(times).to eq([start_time, start_time + 5, start_time + 10])
    end

    it "asks the cache to prefetch the files found by listing again" do
      rt_times = [start_time, start_time + 10]
      later_paths = [
        log_path("INST", start_time + 20, start_time + 20),
        log_path("INST", start_time + 30, start_time + 30),
      ]
      files = { log_path("INST", rt_times[0], rt_times[-1]) => rt_times }
      serve_files(files)
      hinted = []
      allow(@bucket_file_cache).to receive(:hint) { |paths| hinted << paths }

      sent = 0
      reader.each do |_packet, _topic|
        files[later_paths[0]] = [start_time + 20]
        files[later_paths[1]] = [start_time + 30]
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

    it "defaults to 10" do
      ENV.delete('OPENC3_STREAMING_PREFETCH_FILES')
      expect(StreamingObjectFileReader.prefetch_files_setting).to eq(10)
    end

    it "treats a negative setting as 0 so readers still build" do
      ENV['OPENC3_STREAMING_PREFETCH_FILES'] = '-1'
      expect(StreamingObjectFileReader.prefetch_files_setting).to eq(0)

      stub_const("StreamingObjectFileReader::PREFETCH_FILES", StreamingObjectFileReader.prefetch_files_setting)
      serve_files(log_path("INST", start_time, start_time) => [start_time])
      expect(read_all_times(reader)).to eq([start_time])
    end
  end

  describe "#close" do
    # next_packet_and_topic only unreserves a file once its reader runs out of
    # packets. Anything that ends the read early leaves the rest reserved, and
    # a reservation that is never released also blocks BucketFileCache from
    # aging the file out, so it stays on disk for the life of the process.
    it "releases files that are still open" do
      file1 = bucket_file("bucket_file1")
      file2 = bucket_file("bucket_file2")
      reader1 = log_reader(start_time, file1)
      reader2 = log_reader(start_time, file2)
      reader.instance_variable_set(:@open_readers, [reader1, reader2])

      expect(reader1).to receive(:close)
      expect(reader2).to receive(:close)
      expect(@bucket_file_cache).to receive(:unreserve).with(file1)
      expect(@bucket_file_cache).to receive(:unreserve).with(file2)

      reader.close

      expect(reader.instance_variable_get(:@open_readers)).to be_empty
    end

    it "does nothing when no files are open" do
      reader.instance_variable_set(:@open_readers, [])
      expect(@bucket_file_cache).to_not receive(:unreserve)
      expect { reader.close }.to_not raise_error
    end

    it "releases files that only have packets past the end time" do
      times = [end_time + 1, end_time + 2]
      serve_files(log_path("INST", times[0], times[-1]) => times)

      sent = 0
      expect(reader.each { |_packet, _topic| sent += 1 }).to be true

      expect(sent).to eq(0)
      expect(@reserved).to eq(0)
      expect(reader.instance_variable_get(:@open_readers)).to be_empty
    end

    it "releases open files when the caller breaks out of each" do
      file1 = bucket_file("bucket_file1")
      reader.instance_variable_set(:@open_readers, [log_reader(start_time + 1, file1)])
      allow(reader).to receive(:open_current_files)

      expect(@bucket_file_cache).to receive(:unreserve).with(file1)

      reader.each { |_packet, _topic| break } # How a cancelled stream unwinds

      expect(reader.instance_variable_get(:@open_readers)).to be_empty
    end

    it "leaves nothing reserved when every reader runs out normally" do
      file1 = bucket_file("bucket_file1")
      exhausted = double("BufferedPacketLogReader", next_packet_time: nil, bucket_file: file1,
                                                    last_offsets: {}, close: nil)
      reader.instance_variable_set(:@open_readers, [exhausted])
      allow(reader).to receive(:open_current_files)

      # Unreserved once by next_packet_and_topic, and not again by close
      expect(@bucket_file_cache).to receive(:unreserve).with(file1).once

      expect(reader.each { |_packet, _topic| }).to be false
    end
  end
end
