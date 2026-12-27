//! How many pages an article takes: read from the document as it was laid
//! out, never changed here. What takes a layout makes the change, as part of
//! the edit that caused it (`Model.setArticlePages`), and the next layout
//! says whether that is enough.

const std = @import("std");
const model = @import("model.zig");
const place = @import("place.zig");

const Model = model.Model;

pub const Wanted = struct { article: model.ObjectId, pages: u32 };

/// The first article that needs another number of pages, one more or one
/// fewer than it has: more while its last page's body overflows, fewer while
/// that holds none of its text. `placed` is `m` laid out, by
/// `Model.parentSlot`.
pub fn wanted(m: *const Model, placed: []const place.Placed) ?Wanted {
    for (m.articles.items) |a| {
        const last = for (m.spaces.items, 0..) |sp, i| {
            if (sp.page) |pg| if (model.refId(pg.article) == a.id and pg.number == a.pages) break i;
        } else continue;
        const slot = m.parentSlot(.{ .space = last });
        if (slot >= placed.len) continue;
        const pl = &placed[slot];
        const pages = if (overflows(m, last, pl)) a.pages + 1 else if (!holdsText(m, last, pl)) a.pages -| 1 else continue;
        if (pages < 1 or pages > Model.max_article_pages) continue;
        return .{ .article = a.id, .pages = pages };
    }
    return null;
}

fn overflows(m: *const Model, space: usize, pl: *const place.Placed) bool {
    const regions = m.spaces.items[space].regions.items;
    for (pl.issues) |is| if (is.kind == .row_overflow or is.kind == .past_soft_area) if (is.region) |r| {
        if (r < regions.len and regions[r].body) return true;
    };
    return false;
}

fn holdsText(m: *const Model, space: usize, pl: *const place.Placed) bool {
    const here: model.Parent = .{ .space = space };
    const regions = m.spaces.items[space].regions.items;
    // A segment the flow reached: past the first, or with text.
    for (pl.tracks) |t| if (t.parent.eql(here) and t.member < regions.len and regions[t.member].body and t.local > 0) return true;
    for (pl.labels) |l| if (l.run) |r| {
        if (l.tile == null and r.parent.eql(here) and r.region < regions.len and regions[r.region].body) return true;
    };
    // Text placed inside a body track's area.
    for (pl.labels) |l| for (regions) |r| if (r.body) {
        const at = m.posOf(r);
        const bottom = at.y - r.hU() * r.pitchMm();
        const right = at.x + r.wU() * r.pitchMm();
        if (l.box.y1 <= at.y + 0.01 and l.box.y0 >= bottom - 0.01 and l.box.x0 >= at.x - 0.01 and l.box.x1 <= right + 0.01) return true;
    };
    return false;
}

test "an article takes the pages its text needs: more while it overflows, fewer while the last is empty" {
    const gpa = std.testing.allocator;
    const font = @import("graven_font");
    const face = try font.Face.init(gpa, @import("graven_testdata").truetype, 0);
    defer face.deinit();
    const faces = [_]*font.Face{face};
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const body = try m.addStyle("Body", .{ .cap_height = 2.5 });
    const li = try m.addPageLayout("Card", 60, 40);
    const text = try m.addTracks(.{ .space = li }, .{ .name = "Text", .origin = .{ .x = 5, .y = 35 }, .style = body, .count = 5, .length = 10, .pitch = 5 });
    try m.setRegionBody(.{ .space = li }, text, true);
    const flow = try m.addFlow("Rules");
    _ = try m.addArticle("Rules", m.spaces.items[li].id, flow);
    try m.syncArticles();

    const settle = struct {
        fn f(mm: *Model, fs: []const *font.Face) !u32 {
            for (0..40) |_| {
                var labels: place.Labels = .init(gpa, fs);
                defer labels.deinit();
                const placed = try place.solveAll(gpa, mm, &labels);
                defer {
                    for (placed) |*p| p.deinit();
                    gpa.free(placed);
                }
                const w = wanted(mm, placed) orelse return mm.articles.items[0].pages;
                try mm.setArticlePages(w.article, w.pages);
                try mm.syncArticles();
            }
            return error.NeverSettles;
        }
    }.f;
    const first = (try m.articlePages(gpa, m.articles.items[0].id));
    const page: model.Parent = .{ .space = first[0].? };
    gpa.free(first);
    const words: [30][22]u8 = @splat("some words that go on ".*);
    _ = try m.insertText(page, 0, .{ .index = 0 }, std.mem.sliceAsBytes(&words), body);
    const many = try settle(&m, &faces);
    try std.testing.expect(many > 2);
    // Pages it does not need go again.
    try m.setArticlePages(m.articles.items[0].id, many + 3);
    try m.syncArticles();
    try std.testing.expectEqual(many, try settle(&m, &faces));
}
