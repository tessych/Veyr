pragma Singleton

import QtQuick
import Quickshell
import "SpringMath.js" as SpringMath

Singleton {
    function coefficients(stiffness, damping, mass, seconds) {
        return typeof Quickshell.springCoefficients === "function" ? Quickshell.springCoefficients(stiffness, damping, mass, seconds) : SpringMath.coefficients(stiffness, damping, mass, seconds);
    }

    function frameCoefficients(stiffness, damping, mass, frameTime) {
        return typeof Quickshell.springFrameCoefficients === "function" ? Quickshell.springFrameCoefficients(stiffness, damping, mass, frameTime) : SpringMath.coefficients(stiffness, damping, mass, frameTime);
    }
}
