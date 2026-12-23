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

require_relative 'streaming_object_collection'
require 'openc3/logs/buffered_packet_log_reader'
require 'openc3/utilities/bucket_utilities'

class StreamingObjectFileReader
  FILE_TIMESTAMP_FORMAT = "%Y%m%d%H%M%S%N"
  DIRECTORY_TIMESTAMP_FORMAT = "%Y%m%d"

  # Number of upcoming files, in start time order, queued with BucketFileCache
  # for background download. Bounded so one long request can't fill the queue
  # and the disk cache for every other request in the process.
  # @return [Integer] OPENC3_STREAMING_PREFETCH_FILES (default 10), at least 0
  def self.prefetch_files_setting
    [(ENV['OPENC3_STREAMING_PREFETCH_FILES'] || 10).to_i, 0].max
  end
  PREFETCH_FILES = prefetch_files_setting

  def initialize(collection, scope:)
    @scope = scope
    @collection = collection
    targets_and_types, start_time, end_time, _packets_by_target = collection.target_info
    @historical_file_list = {}
    @file_start_times = {}
    build_file_list(targets_and_types, start_time, end_time, overlap: true)
    prefetch()
    @open_readers = []
    @extend_file_list = true
    @start_time = start_time
    @end_time = end_time
    @current_time = start_time
  end

  # Yields every packet between the start and end times.
  #
  # Reads past the end time rather than stopping there, because a stored file can
  # go back in time: it holds a batch of one packet type followed by a batch of
  # the next. The file list only has files that overlap the time range, so this
  # reads at most the rest of those files.
  #
  # @return [Boolean] Whether a packet past the end time was found, which means
  #   all the packets asked for have been read
  def each
    reached_end_time = false
    while true
      packet, topic = read()
      if packet and topic
        time = packet.packet_time
        next if time < @start_time

        if @end_time and time > @end_time
          reached_end_time = true
          next
        end
        yield packet, topic
      else
        break
      end
    end
    return reached_end_time
  ensure
    close()
  end

  # Release every file still open. next_packet_and_topic only unreserves a file
  # once its reader runs out of packets, so the caller breaking out of each to
  # cancel would otherwise leak those reservations for the life of the process,
  # keeping the files on disk and out of reach of BucketFileCache's age out sweep.
  # Offsets are deliberately not applied here: the stream is over, and the
  # handoff to realtime only uses offsets from readers that finished.
  def close
    @open_readers.each do |reader|
      reader.close
      BucketFileCache.unreserve(reader.bucket_file)
    end
    @open_readers = []
  end

  def read
    extend_file_list() if @extend_file_list and @file_list.empty?
    return next_packet_and_topic()
  end

  # Lists the bucket once more after every file found so far has been opened,
  # to pick up files uploaded since the stream started. This runs at the start
  # of a read rather than while opening files, so it happens after the packets
  # already read have been sent rather than before the first one.
  def extend_file_list
    targets_and_types, _start_time, end_time, _packets_by_target = @collection.target_info
    build_file_list(targets_and_types, @current_time, end_time)
    @extend_file_list = false
    prefetch()
  end

  # Opens the files that could hold a packet at or before next_time, in start
  # time order. A log file's start time is the earliest packet in it, so a file
  # starting after next_time can wait. With nothing open (next_time nil) it
  # opens the earliest file left.
  #
  # @param next_time [Time|nil] Time of the earliest packet waiting in an open file
  # @return [Boolean] Whether any file was opened
  def open_current_files(next_time = nil)
    opened = false
    while (bucket_path = @file_list[0])
      break if next_time and file_start_time(bucket_path) > next_time

      @file_list.shift
      @file_start_times.delete(bucket_path)
      reader = open_file(bucket_path)
      opened = true
      time = reader.next_packet_time(false)
      next_time = time if time and (next_time.nil? or time < next_time)
    end
    prefetch() if opened
    return opened
  end

  def next_packet_and_topic
    while true
      next_reader, next_time = earliest_reader()
      # Opening a file can put an earlier packet ahead of next_reader's
      break unless open_current_files(next_time)
    end
    return nil unless next_reader

    packet = next_reader.buffered_read(false)
    @current_time = packet.packet_time
    topic = next_reader.bucket_file.topic_prefix + '__' + packet.packet_name
    return packet, topic
  end

  # Finds the open reader with the earliest packet, and closes and releases
  # the readers that have run out of packets.
  #
  # @return [Array<BufferedPacketLogReader|nil, Time|nil>] The reader and its packet time
  def earliest_reader
    next_time = nil
    next_reader = nil
    closed_readers = nil
    @open_readers.each do |reader|
      time = reader.next_packet_time(false)
      if time
        if next_time.nil? or time < next_time
          next_time = time
          next_reader = reader
        end
      else
        reader.close
        BucketFileCache.unreserve(reader.bucket_file)
        closed_readers ||= []
        closed_readers << reader
      end
    end
    if closed_readers
      closed_readers.each do |reader|
        @open_readers.delete(reader)
        @collection.apply_last_offsets(reader.last_offsets)
      end
    end
    return next_reader, next_time
  end

  def open_file(bucket_path)
    bucket_file = BucketFileCache.reserve(bucket_path)
    reader = OpenC3::BufferedPacketLogReader.new(bucket_file)
    reader.open(bucket_file.local_path)
    @open_readers << reader
    return reader
  end

  # Queue the next few files for background download
  def prefetch
    BucketFileCache.hint(@file_list.first(PREFETCH_FILES)) unless @file_list.empty?
  end

  def build_file_list(targets_and_types, start_time, end_time, overlap: false)
    list = []
    targets_and_types.each do |target_and_type|
      target_name, cmd_or_tlm, stream_mode = target_and_type.split("__")
      prefix = "#{@scope}/#{stream_mode.to_s.downcase}_logs/#{cmd_or_tlm.to_s.downcase}/#{target_name}"
      list.concat(OpenC3::BucketUtilities.files_between_time(ENV['OPENC3_LOGS_BUCKET'], prefix, start_time, end_time, file_suffix: ".bin.gz", overlap: overlap))
    end
    # Merge in start time order. Sorting by bucket path would put every file
    # of one target ahead of the next target's.
    @file_list = list.uniq.reject { |file| @historical_file_list[file] }
    @file_list.each { |file| @historical_file_list[file] = true }
    @file_list.sort_by! { |file| [file_start_time(file), file] }
  end

  # @return [Time] Start time from the file name, parsed once per file
  def file_start_time(bucket_path)
    @file_start_times[bucket_path] ||= get_file_times(bucket_path)[0]
  end

  def get_file_times(bucket_path)
    basename = File.basename(bucket_path)
    file_start_timestamp, file_end_timestamp, _other = basename.split("__")
    file_start_time = DateTime.strptime(file_start_timestamp, FILE_TIMESTAMP_FORMAT).to_time
    file_end_time = DateTime.strptime(file_end_timestamp, FILE_TIMESTAMP_FORMAT).to_time
    return file_start_time, file_end_time
  end
end
