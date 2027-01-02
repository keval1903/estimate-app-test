import { useState, useCallback, useRef, useEffect } from 'react'

const MESSAGES = {
  'not-allowed': 'Microphone is blocked. Allow it in the browser settings for this site.',
  'service-not-allowed': 'Microphone is blocked. Allow it in the browser settings for this site.',
  'audio-capture': 'No microphone found, or another app is using it.',
  'network': 'Voice search needs internet. Check the connection and try again.',
  'no-speech': 'Did not hear anything. Tap the mic and speak again.',
  'language-not-supported': 'Voice search is not available for this language on this device.'
}

/**
 * Speak one product at a time; it stops by itself after a short pause.
 *  onInterim(text)         while speaking
 *  onResult(alternatives)  once at the end: the phone's guesses, best first
 *  onMessage(text)         a problem to show to the user
 */
export function useVoiceSearch({ onInterim, onResult, onMessage, language = 'en-IN' }) {
  const [isListening, setIsListening] = useState(false)
  const [error, setError] = useState(null)
  const recognitionRef = useRef(null)
  const handlers = useRef({})
  useEffect(() => { handlers.current = { onInterim, onResult, onMessage } })

  // Leaving the page switches the microphone off.
  useEffect(() => () => {
    const r = recognitionRef.current
    recognitionRef.current = null
    r?.abort()
  }, [])

  const report = useCallback(msg => {
    setError(msg)
    if (handlers.current.onMessage) handlers.current.onMessage(msg)
    else alert(msg)
  }, [])

  const startListening = useCallback(() => {
    if (recognitionRef.current) return // already on
    const SpeechRecognition = window.SpeechRecognition || window.webkitSpeechRecognition
    if (!SpeechRecognition) {
      report('Voice search does not work in this browser. Try Chrome.')
      return
    }
    const recognition = new SpeechRecognition()
    recognition.lang = language
    recognition.continuous = false // on Android, continuous mode repeats words and never stops
    recognition.interimResults = true
    recognition.maxAlternatives = 5

    let heard = ''        // latest text, used if the phone stops without a final result
    let alternatives = null
    const mine = () => recognitionRef.current === recognition

    recognition.onstart = () => { if (mine()) { setIsListening(true); setError(null) } }
    recognition.onresult = event => {
      if (!mine()) return
      const results = Array.from(event.results)
      heard = results.map(r => r[0].transcript.trim()).join(' ').trim()
      if (results.length && results.every(r => r.isFinal)) {
        // Usually one part. With more, every guess for the last part follows the earlier parts.
        const before = results.slice(0, -1).map(r => r[0].transcript.trim()).join(' ')
        alternatives = Array.from(results[results.length - 1]).map(a => `${before} ${a.transcript}`.trim())
      } else {
        alternatives = null
      }
      if (heard) handlers.current.onInterim?.(heard)
    }
    recognition.onerror = event => {
      if (!mine() || event.error === 'aborted') return
      console.error('Speech recognition error:', event.error)
      if (event.error === 'no-speech' && heard) return
      report(MESSAGES[event.error] || `Voice search failed (${event.error}). Try again.`)
    }
    recognition.onend = () => {
      if (!mine()) return
      recognitionRef.current = null
      setIsListening(false)
      const guesses = alternatives?.length ? alternatives : heard ? [heard] : []
      if (guesses.length) handlers.current.onResult?.(guesses)
    }

    recognitionRef.current = recognition
    try {
      recognition.start()
    } catch (err) {
      recognitionRef.current = null
      setIsListening(false)
      report(`Voice search could not start: ${err.message}`)
    }
  }, [language, report])

  const stopListening = useCallback(() => { recognitionRef.current?.stop() }, [])

  // Switch the microphone off and ignore what was heard.
  const cancelListening = useCallback(() => {
    const r = recognitionRef.current
    if (!r) return
    recognitionRef.current = null
    setIsListening(false)
    r.abort()
  }, [])

  return { isListening, error, startListening, stopListening, cancelListening }
}
