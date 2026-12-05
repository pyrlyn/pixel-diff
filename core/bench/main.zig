//! Stage-by-stage benchmark of the core: `zig build bench -Doptimize=fast -- expected.png actual.png`.
const std = @import("std");
const pd = @import("pixeldiff");

const max_input_bytes = 512 * 1024 * 1024;
const ns_per_ms: f64 = 1_000_000.0;
const title = "bench";

fn elapsedMs(io: std.Io, start: std.Io.Timestamp) f64 {
    const d = start.durationTo(std.Io.Clock.awake.now(io));
    return @as(f64, @floatFromInt(d.toNanoseconds())) / ns_per_ms;
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) {
        std.debug.print("usage: bench <expected.png> <actual.png>\n", .{});
        return error.InvalidArguments;
    }
    const cwd = std.Io.Dir.cwd();
    const expected_bytes = try cwd.readFileAlloc(io, args[1], gpa, .limited(max_input_bytes));
    defer gpa.free(expected_bytes);
    const actual_bytes = try cwd.readFileAlloc(io, args[2], gpa, .limited(max_input_bytes));
    defer gpa.free(actual_bytes);

    var t = std.Io.Clock.awake.now(io);
    var expected = try pd.png.decode(gpa, expected_bytes);
    defer expected.deinit(gpa);
    var actual = try pd.png.decode(gpa, actual_bytes);
    defer actual.deinit(gpa);
    std.debug.print("decode x2       {d:8.1} ms\n", .{elapsedMs(io, t)});

    t = std.Io.Clock.awake.now(io);
    var result = try pd.compare.compare(gpa, expected, actual, .{});
    defer result.deinit();
    std.debug.print("compare         {d:8.1} ms  ({d} regions)\n", .{ elapsedMs(io, t), result.regions.len });

    t = std.Io.Clock.awake.now(io);
    var composite = try pd.render.composite(gpa, result, title, .{});
    defer composite.deinit(gpa);
    std.debug.print("composite       {d:8.1} ms\n", .{elapsedMs(io, t)});

    inline for (.{ .fast, .default }) |level| {
        t = std.Io.Clock.awake.now(io);
        const bytes = try pd.png.encode(gpa, composite, level);
        defer gpa.free(bytes);
        std.debug.print("encode {s:<8} {d:8.1} ms  ({d} bytes)\n", .{ @tagName(level), elapsedMs(io, t), bytes.len });
    }

    t = std.Io.Clock.awake.now(io);
    const input = try pd.png.encode(gpa, actual, .fast);
    defer gpa.free(input);
    std.debug.print("encode input    {d:8.1} ms\n", .{elapsedMs(io, t)});

    t = std.Io.Clock.awake.now(io);
    const page = try pd.html.renderHtml(gpa, result, title, .{});
    defer gpa.free(page);
    std.debug.print("html            {d:8.1} ms  ({d} bytes)\n", .{ elapsedMs(io, t), page.len });

    t = std.Io.Clock.awake.now(io);
    const json = try pd.report.resultJson(gpa, result, title);
    defer gpa.free(json);
    std.debug.print("json            {d:8.1} ms\n", .{elapsedMs(io, t)});

    t = std.Io.Clock.awake.now(io);
    for (result.regions) |region| {
        var c = try pd.render.crop(gpa, result, region, .diff, .{});
        c.deinit(gpa);
    }
    std.debug.print("crops (diff)    {d:8.1} ms\n", .{elapsedMs(io, t)});
}
