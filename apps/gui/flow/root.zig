//! The flow viewport: the galley and its editor face (view), flow styles and
//! templates (styles), Properties sections (props), the flow cursor and
//! selection (caret), typing and clipboard (edit), cases of sorts (cases).
//! Other files reach it through these names.
pub const view = @import("view.zig");
pub const edit = @import("edit.zig");
pub const styles = @import("styles.zig");
pub const props = @import("props.zig");
pub const caret = @import("caret.zig");
pub const cases = @import("cases.zig");
pub const table = @import("table.zig");

pub const TrackCursor = caret.TrackCursor;
pub const caseHint = cases.caseHint;
pub const caseOverlay = cases.caseOverlay;
pub const caseQueryAdd = cases.caseQueryAdd;
pub const caseSort = cases.caseSort;
pub const cursorAt = caret.cursorAt;
pub const cursorKeysReach = caret.cursorKeysReach;
pub const cursorPlace = caret.cursorPlace;
pub const drawFlowSelection = caret.drawFlowSelection;
pub const drawGalley = view.drawGalley;
pub const fitRegion = caret.fitRegion;
pub const flowAction = edit.flowAction;
pub const flowItems = caret.flowItems;
pub const flowProperties = props.flowProperties;
pub const flowStops = caret.flowStops;
pub const flowStyleClear = styles.flowStyleClear;
pub const flowStyleProperties = styles.flowStyleProperties;
pub const flowStyleSaveTemplate = styles.flowStyleSaveTemplate;
pub const flowStyleUpdateAll = styles.flowStyleUpdateAll;
pub const flowStyled = styles.flowStyled;
pub const flowsProperties = props.flowsProperties;
pub const galleyLineKey = view.galleyLineKey;
pub const galleyProperties = props.galleyProperties;
pub const galleyShown = view.galleyShown;
pub const insertSort = cases.insertSort;
pub const isBreak = caret.isBreak;
pub const isModifierKey = edit.isModifierKey;
pub const leadingProps = styles.leadingProps;
pub const modelItem = caret.modelItem;
pub const noteTextFocus = caret.noteTextFocus;
pub const openFlowSpace = view.openFlowSpace;
pub const placedTrack = caret.placedTrack;
pub const runAtCursor = caret.runAtCursor;
pub const segmentCount = caret.segmentCount;
pub const segmentOrigin = caret.segmentOrigin;
pub const stopAt = caret.stopAt;
pub const styleNewFlow = styles.styleNewFlow;
pub const styleSizeProps = styles.styleSizeProps;
pub const templateProperties = styles.templateProperties;
pub const textDragTo = caret.textDragTo;
pub const textPress = caret.textPress;
pub const threadProperties = props.threadProperties;
pub const trackLocal = caret.trackLocal;
pub const tracksIn = caret.tracksIn;
pub const typingStyle = edit.typingStyle;
pub const validateCursor = caret.validateCursor;
