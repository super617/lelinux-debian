import gi
gi.require_version('Atspi', '2.0')
from gi.repository import Atspi


def info(node):
    try:
        name = node.get_name()
    except Exception:
        name = '?'
    try:
        role = node.get_role_name()
    except Exception:
        role = '?'
    try:
        e = node.get_extents(Atspi.CoordType.SCREEN)
        ext = f'{e.x},{e.y} {e.width}x{e.height}'
    except Exception:
        ext = '?'
    try:
        states = node.get_state_set()
        shown = states.contains(Atspi.StateType.SHOWING)
        vis = states.contains(Atspi.StateType.VISIBLE)
    except Exception:
        shown = vis = None
    return name, role, ext, shown, vis


def walk(node, depth, maxdepth):
    if depth > maxdepth:
        return
    name, role, ext, shown, vis = info(node)
    print(f'{"  " * depth}{role} "{name}" ext={ext} showing={shown} visible={vis}')
    try:
        n = node.get_child_count()
    except Exception:
        return
    for i in range(n):
        try:
            walk(node.get_child_at_index(i), depth + 1, maxdepth)
        except Exception:
            pass


desk = Atspi.get_desktop(0)
walk(desk, 0, 3)
