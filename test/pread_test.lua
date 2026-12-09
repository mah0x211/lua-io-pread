local testcase = require('testcase')
local assert = require('assert')
local fork = require('testcase.fork')
local nonblock = require('testcase.nonblock')
local nosigchld = require('testcase.nosigchld')
local timer = require('testcase.timer')
local pread = require('io.pread')

function testcase.pread()
    local f = assert(io.tmpfile())
    f:write('hello pread world')
    f:seek('set', 0)

    -- test that read from a file
    local s, err, again = pread(f, 1024)
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, 'hello pread world')

    -- test that file position is not changed
    s, err, again = pread(f, 1024)
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, 'hello pread world')

    -- test that read from a file with current position
    f:seek('set', 3)
    s, err, again = pread(f, 10)
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, 'lo pread w')

    -- test that return a remaining bytes if number of bytes is greater than remaining bytes
    s, err, again = pread(f, 0x1FFFFFFFFFFFFF)
    assert.equal(s, 'lo pread world')
    assert.is_nil(err)
    assert.is_nil(again)

    -- test that read all bytes from a current position if number of bytes is not passed
    s, err, again = pread(f)
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, 'lo pread world')

    -- test that read with offset
    s, err, again = pread(f, nil, 0)
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, 'hello pread world')

    -- test that return nil if determines that reaches end of file before reading any data
    s, err, again = pread(f, nil, 1024)
    assert.is_nil(s)
    assert.is_nil(err)
    assert.is_true(again)

    -- test that return nil if reaches end of file
    s, err, again = pread(f, 1024, 1024)
    assert.is_nil(s)
    assert.is_nil(err)
    assert.is_true(again)

    -- test that return nil if number of bytes is equal to 0
    s, err, again = pread(f, 0)
    assert.is_nil(s)
    assert.is_nil(err)
    assert.is_nil(again)

    -- test that lseek fails if invalid file descriptor is passed
    s, err, again = pread(-1)
    assert.is_nil(s)
    assert.is_nil(again)
    assert.re_match(err, 'EBADF.+lseek')

    -- test that fstat fails if invalid file descriptor is passed
    s, err, again = pread(-1, nil, 1)
    assert.is_nil(s)
    assert.is_nil(again)
    assert.re_match(err, 'EBADF.+fstat')

    -- test that throw error if file is not integer or file* object
    err = assert.throws(pread, 'not a file')
    assert.match(err, 'FILE* expected, got string')
end

function testcase.pread_eof_at_exact_file_size()
    local f = assert(io.tmpfile())
    f:write('hello pread world')
    f:seek('set', 0)

    -- test that return again if offset is exactly at the end of file
    local s, err, again = pread(f, nil, 17)
    assert.is_nil(s)
    assert.is_nil(err)
    assert.is_true(again)
end

function testcase.pread_fails_on_closed_file()
    local f = assert(io.tmpfile())
    f:write('hello pread world')
    f:close()

    -- test that a closed file returns EBADF without using its file descriptor
    for _, offset in ipairs({
        false,
        0,
    }) do
        local s, err, again = pread(f, 5, offset or nil)
        assert.is_nil(s)
        assert.is_nil(again)
        assert.re_match(err, 'EBADF.+pread')
    end

    -- test that arguments are checked and zero bytes are ignored before that
    local err = assert.throws(pread, f, 'x')
    assert.match(err, 'integer expected, got string')
    local s, perr, again = pread(f, 0)
    assert.is_nil(s)
    assert.is_nil(perr)
    assert.is_nil(again)
end

function testcase.pread_follows_stdio_buffer_of_file()
    local name = os.tmpname()
    local f = assert(io.open(name, 'w'))
    f:write('0123456789')
    f:close()

    -- test that omitted offset means the stream position after buffered reads
    f = assert(io.open(name, 'r'))
    assert.equal(f:read(2), '01')
    local s, err, again = pread(f, 3)
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, '234')

    -- test that the stream position is not changed
    assert.equal(f:seek('cur'), 2)
    assert.equal(f:read(2), '23')
    f:close()

    -- test that data written to the stream but not yet flushed is read
    f = assert(io.open(name, 'w+'))
    f:write('abc')
    s, err, again = pread(f, 3, 0)
    f:close()
    os.remove(name)
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, 'abc')
end

function testcase.pread_reads_non_regular_file()
    local f = assert(io.open('/dev/zero', 'r'))

    -- test that nbytes is used as given when st_size is not the data length
    local s, err, again = pread(f, 10, 0)
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, string.rep('\0', 10))

    -- test that nbytes is required for a file that is not a regular file
    err = assert.throws(pread, f)
    f:close()
    assert.match(err, 'nbytes is required for a non-regular file')
end

function testcase.pread_fails_on_negative_arguments()
    local f = assert(io.tmpfile())
    f:write('hello pread world')
    f:seek('set', 0)

    -- test that explicitly negative nbytes or offset returns EINVAL
    local function fails_with_einval(...)
        local s, err, again = pread(f, ...)
        assert.is_nil(s)
        assert.is_nil(again)
        assert.re_match(err, 'EINVAL.+pread')
    end
    fails_with_einval(5, -1)
    fails_with_einval(-1)
    fails_with_einval(-1, 0)
    fails_with_einval(0, -1)

    -- test that nil is treated as omitted
    local s, err, again = pread(f, 5, nil)
    f:close()
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, 'hello')

    -- test that negative nbytes returns EINVAL for a non-regular file too
    f = assert(io.open('/dev/zero', 'r'))
    s, err, again = pread(f, -5, 0)
    f:close()
    assert.is_nil(s)
    assert.is_nil(again)
    assert.re_match(err, 'EINVAL.+pread')
end

function testcase.pread_reads_data_larger_than_buffer_size()
    local data = string.rep('0123456789abcdef', 4096)
    local f = assert(io.tmpfile())
    f:write(data)

    -- test that data larger than LUAL_BUFFERSIZE is read
    local s, err, again = pread(f, nil, 0)
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, data)

    s, err, again = pread(f, 10000, 100)
    f:close()
    assert.is_nil(err)
    assert.is_nil(again)
    assert.equal(s, data:sub(101, 10100))
end

function testcase.pread_fails_on_flush_error()
    local f = io.open('/dev/full', 'w')
    if not f then
        -- /dev/full is not available on this platform
        return
    end

    -- test that a failure to flush the buffered data returns the error
    f:write('x')
    local s, err, again = pread(f, 1, 0)
    f:close()
    assert.is_nil(s)
    assert.is_nil(again)
    assert.re_match(err, 'ENOSPC.+fflush')
end

function testcase.pread_fails_on_memory_allocation()
    local f = assert(io.open('/dev/zero', 'r'))

    -- test that a failure to allocate the read buffer returns ENOMEM
    local s, err, again = pread(f, 0x1FFFFFFFFFFFFF, 0)
    f:close()
    assert.is_nil(s)
    assert.is_nil(again)
    assert.re_match(err, 'ENOMEM.+pread')
end

function testcase.pread_fails_on_write_only_descriptor()
    local name = os.tmpname()
    local f = assert(io.open(name, 'w'))
    f:write('hello pread world')
    f:flush()

    -- test that pread fails with EBADF on a write-only descriptor
    local s, err, again = pread(f, 5, 0)
    f:close()
    os.remove(name)
    assert.is_nil(s)
    assert.is_nil(again)
    assert.re_match(err, 'EBADF.+pread')
end

function testcase.pread_returns_again_on_nonblocking_device()
    local f, err = io.open('/dev/rtc0', 'r')
    if not f then
        print('skip: this test cannot be run on this platform: ' .. err)
        return
    end

    -- test that return again if no data is available on a non-blocking file.
    -- /dev/rtc0 has no data to read unless its interrupts are enabled, and
    -- the read size must be at least sizeof(unsigned int).
    assert.is_false(nonblock(f, true))
    local s, again
    s, err, again = pread(f, 8, 0)
    f:close()
    assert.is_nil(s)
    assert.is_nil(err)
    assert.is_true(again)
end

function testcase.pread_returns_again_on_interrupted_read()
    local f, err = io.open('/dev/rtc0', 'r')
    if not f then
        print('skip: this test cannot be run on this platform: ' .. err)
        return
    end

    -- test that return again if a blocking read is interrupted by a signal.
    -- /dev/rtc0 blocks on read because it has no data unless its interrupts
    -- are enabled. The child exits after 50 ms, and its SIGCHLD is handled
    -- without SA_RESTART, so pread(2) fails with EINTR.
    assert(nosigchld(true))
    local p = assert(fork())
    if p:is_child() then
        timer.sleep(0.05)
        os.exit(0)
    end

    local s, again
    s, err, again = pread(f, 8, 0)
    f:close()
    p:wait()
    assert(nosigchld(false))
    assert.is_nil(s)
    assert.is_nil(err)
    assert.is_true(again)
end
