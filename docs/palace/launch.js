const query = new URLSearchParams(location.search);
if (query.has("flight") || query.has("capture")) {
  document.getElementById("flight-css").media = "all";
  document.getElementById("flyover").hidden = false;
  await import("./island.js");
} else {
  await import("./bay.js");
}
