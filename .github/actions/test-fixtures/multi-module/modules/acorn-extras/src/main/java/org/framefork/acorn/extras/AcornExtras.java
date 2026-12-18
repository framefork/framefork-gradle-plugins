package org.framefork.acorn.extras;

import org.framefork.acorn.Acorn;

/**
 * Something that uses the core module.
 */
public final class AcornExtras
{

    private AcornExtras()
    {
    }

    /**
     * Gives the name of the core module twice.
     *
     * @return the name, twice
     */
    public static String twice()
    {
        return Acorn.name() + Acorn.name();
    }

}
