(function () {
  document.documentElement.classList.add("js");

  document.querySelectorAll(".tabs").forEach(function (nav) {
    nav.querySelectorAll(".tab").forEach(function (tab) {
      tab.addEventListener("click", function () {
        nav.querySelectorAll(".tab").forEach(function (t) { t.classList.remove("active"); });
        document.querySelectorAll(".panel").forEach(function (p) { p.classList.remove("active"); });
        tab.classList.add("active");
        var panel = document.getElementById(tab.getAttribute("data-tab"));
        if (panel) { panel.classList.add("active"); }
      });
    });
  });

  document.querySelectorAll("table.sortable").forEach(function (table) {
    var body = table.tBodies[0];
    table.tHead.querySelectorAll("th").forEach(function (th, index) {
      th.addEventListener("click", function () {
        var numeric = th.getAttribute("data-type") === "num";
        var dir = th.classList.contains("asc") ? -1 : 1;
        table.tHead.querySelectorAll("th").forEach(function (other) { other.classList.remove("asc", "desc"); });
        th.classList.add(dir === 1 ? "asc" : "desc");
        var rows = Array.prototype.slice.call(body.rows);
        rows.sort(function (a, b) {
          var x = a.cells[index].getAttribute("data-sort") || "";
          var y = b.cells[index].getAttribute("data-sort") || "";
          if (numeric) { x = parseFloat(x); y = parseFloat(y); x = isNaN(x) ? -1 : x; y = isNaN(y) ? -1 : y; return (x - y) * dir; }
          return x.localeCompare(y) * dir;
        });
        rows.forEach(function (row) { body.appendChild(row); });
      });
    });
  });

  document.querySelectorAll(".tablewrap").forEach(function (wrap) {
    var filter = wrap.querySelector(".filter");
    if (filter) {
      filter.addEventListener("input", function () {
        var needle = filter.value.toLowerCase();
        wrap.querySelectorAll("tbody tr").forEach(function (row) {
          row.style.display = row.textContent.toLowerCase().indexOf(needle) === -1 ? "none" : "";
        });
      });
    }
    var button = wrap.querySelector(".copyids");
    if (button) {
      button.addEventListener("click", function () {
        var ids = ["channel_id"];
        wrap.querySelectorAll("tbody tr").forEach(function (row) {
          if (row.style.display !== "none") { ids.push(row.getAttribute("data-id")); }
        });
        var text = ids.join("\n");
        var note = wrap.querySelector(".copied");
        var done = function () { if (note) { note.textContent = "Copied " + (ids.length - 1) + " IDs"; } };
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(text).then(done, function () { fallback(text, done); });
        } else { fallback(text, done); }
      });
    }
  });

  function fallback(text, done) {
    var area = document.createElement("textarea");
    area.value = text;
    document.body.appendChild(area);
    area.select();
    try { document.execCommand("copy"); done(); } catch (e) { /* ignore */ }
    document.body.removeChild(area);
  }
})();
